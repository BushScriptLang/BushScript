import { lookup } from "./state.js";

const TOKEN = /\s*(?:(\d+(?:\.\d+)?)|("(?:[^"\\]|\\.)*")|([\p{L}_][\p{L}\p{N}_]*(?:\.[\p{L}_][\p{L}\p{N}_]*)*)|(==|!=|<=|>=|&&|\|\||[-+*\/%<>!(),]))/uy;

//bin operators
const BINARY = {
    "or": [1, (a, b) => () => a() || b()],
    "and": [2, (a, b) => () => a() && b()],
    "==": [3, (a, b) => () => a() == b()],
    "!=": [3, (a, b) => () => a() != b()],
    "<": [4, (a, b) => () => a() < b()],
    ">": [4, (a, b) => () => a() > b()],
    "<=": [4, (a, b) => () => a() <= b()],
    ">=": [4, (a, b) => () => a() >= b()],
    "+": [5, (a, b) => () => a() + b()],
    "-": [5, (a, b) => () => a() - b()],
    "*": [6, (a, b) => () => a() * b()],
    "/": [6, (a, b) => () => a() / b()],
    "%": [6, (a, b) => () => a() % b()],
}

//names that are values ​​and not variables
const CONSTANTS = { true: true, false: false, null: null }

function tokenize(src) {
    src = src.trimEnd();
    const out = []
    TOKEN.lastIndex = 0

    while (TOKEN.lastIndex < src.length) {
        const start = TOKEN.lastIndex
        const m = TOKEN.exec(src);
        if (!m) { throw new Error(`unexpected character '${src.slice(start).trim()[0]}'`) }

        const [, num, str, id, op] = m

        if (num !== undefined) out.push({ type: "lit", value: Number(num) })
        else if (str !== undefined) out.push({ type: "lit", value: str.slice(1, -1) })
        else if (id !== undefined) out.push({ type: "id", value: id })
        else out.push({ type: "op", value: op })
    }

    return out
}

// returns a function that takes no arguments and outputs the expression
export function compile(src) {
    const tokens = tokenize(src)
    let pos = 0

    const isOp = (t, v) => t?.type === "op" && t.value === v

    function primary() {
        const t = tokens[pos++]
        if (!t) { throw new Error("unexpected end of expression") }

        if (t.type === "lit") return () => t.value

        if (t.type === "id") {
            if (Object.hasOwn(CONSTANTS, t.value)) return () => CONSTANTS[t.value];
            return () => {
                const v = lookup(t.value);
                if (v === undefined) throw new Error(`variable '${t.value}' not found`);
                return v;
            };
        }

        if (isOp(t, "!")) { const x = primary(); return () => !x() }
        if (isOp(t, "-")) { const x = primary(); return () => -x() }

        if (isOp(t, "(")) {
            const inner = expression(1);
            if (!isOp(tokens[pos++], ")")) { throw new Error("expected ')'") }
            return inner;
        }

        throw new Error(`unexpected '${t.value}'`)
    }


    function expression(minPrec) {
        let left = primary();

        while (true) {
            const t = tokens[pos]
            const rule = t?.type === "op" ? BINARY[t.value] : undefined;
            if (!rule || rule[0] < minPrec) return left;
            pos++;
            left = rule[1](left, expression(rule[0] + 1));
        }
    }


    const result = expression(1);
    if (pos < tokens.length) { throw new Error(`unexpected '${tokens[pos].value}'`) }
    return result;
}


