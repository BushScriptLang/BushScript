import * as std from "qjs:std";
import * as os from "qjs:os";
import {
    args, lines, state, scopes, functions, blocks,
    setVar, getStrType, commands, methods, lookup
} from "./state.js";
import { parsedLines } from "./parser.js";



let index = 0;
const functionStack = [];

function callFn(name, argTokens, retVar = null, retIsLocal = false) {
    const func = functions[name]
    const argVals = argTokens.map(getStrType);

    if (argVals.length !== func.params.length) {
        std.printf("[BSH] incorrect number of arguments for function '%s' on %s\n", name, index + 1);
        std.exit(1);
    }

    if (functionStack.length > 1000) {
        std.printf("[BSH] stack overflow %s\n", name);
        std.exit(1);
    }

    const frame = new Map();
    func.params.forEach((p, i) => frame.set(p, argVals[i]));

    functionStack.push({
        returnIndex: index + 1,
        endIndex: func.endIndex,
        scopeDepth: scopes.length,
        prevBase: state.scopeBase,
        retVar,
        retIsLocal
    })

    scopes.push(frame);
    state.scopeBase = scopes.length - 1;
    index = func.startIndex + 1;
}

function returnFromFn(value) {
    const frame = functionStack.pop();
    scopes.length = frame.scopeDepth;
    state.scopeBase = frame.prevBase;
    index = frame.returnIndex;

    if (frame.retVar !== null) {
        setVar(frame.retVar, value ?? "", frame.retIsLocal)
    }
}

function evalCondition(tokens, index) {
    const leftVal = getStrType(tokens[1])
    const op = tokens[2]
    const rightVal = getStrType(tokens[3])

    if (op === undefined && rightVal === undefined && leftVal === true) {
        return true
    } else {
        switch (op) {
            case '==': return leftVal == rightVal;
            case '!=': return leftVal != rightVal;
            case '<=': return leftVal <= rightVal;
            case '>=': return leftVal >= rightVal;
            case '<': return leftVal < rightVal;
            case '>': return leftVal > rightVal;
            default:
                std.printf("[BSH] invalid operator on %s\n", index);
                std.exit(1);
        }
    }


}

export function run() {
    while (index < lines.length && !(index >= state.mainLength && functionStack.length === 0)) {
        const tokens = parsedLines[index];
        if (!tokens || tokens.length === 0) {
            index++;
            continue;
        }

        const instr = tokens[0];

        let jumped = false;

        switch (instr) {
            case "log":
                const toLog = tokens.slice(1).map(getStrType);
                std.printf("%s\n", toLog.join(" "));
                break;
            //local variable
            case "let":
            case "loc":
                const isLocal = instr === "loc";
                const VarName = tokens[1];
                const Operator = tokens[2];
                const VarAction = tokens[3]

                if (Operator !== "=") {
                    std.printf("[BSH] invalid syntax on %s\n", index);
                    std.exit(1);
                }

                //readline method
                if (VarAction === "readLine") {
                    const toWrite = tokens[4];
                    std.out.puts(getStrType(toWrite) ?? "");
                    std.out.flush();
                    let input = std.in.getline();
                    setVar(VarName, input, isLocal);
                } else if (VarAction === "getScriptArg") {
                    const num = getStrType(tokens[4]);
                    if (args[num] !== undefined && !isNaN(num)) {
                        setVar(VarName, args[num], isLocal);
                    } else {
                        std.printf("[BSH] invalid argument to method on %s\n", index + 1);
                        std.exit(1);
                    }
                } else if (VarAction === "time.currentISO") {
                    const result = new Date().toISOString();
                    setVar(VarName, result, isLocal)
                } else if (VarAction === "time.currentUNIX") {
                    const result = Date.now();
                    setVar(VarName, result, isLocal)
                } else if (VarAction === "isNan") {
                    const result = isNaN(getStrType(tokens[4]))
                    setVar(VarName, result, isLocal)
                } else if (VarAction === "String") {
                    const result = String(getStrType(tokens[4]))
                    setVar(VarName, result, isLocal)
                } else if (VarAction === "Number") {
                    const result = Number(getStrType(tokens[4]))
                    setVar(VarName, result, isLocal)
                } else if (methods[VarAction]) {
                    //methods support
                    const methodArgs = tokens.slice(4).map(getStrType);
                    setVar(VarName, methods[VarAction](...methodArgs), isLocal);
                } else if (functions[VarAction]) {
                    callFn(VarAction, tokens.slice(4), VarName, isLocal);
                    jumped = true;
                } else if (VarAction.startsWith("[")) {
                    setVar(VarName, methods["["](...tokens.slice(3).map(getStrType)), isLocal);
                    
                } else {
                    setVar(VarName, blocks[index].expr() , isLocal);
                }
                break;
            //goto command
            case "goto":
                const lineNumber = getStrType(tokens[1]);

                if (
                    typeof lineNumber !== "number" ||
                    lineNumber > lines.length ||
                    lineNumber < 1
                ) {
                    std.printf("[BSH] invalid syntax on %s\n", index);
                    std.exit(1);
                }

                index = lineNumber - 1;
                jumped = true;
                break;
            //wait command
            case "wait":
                const ms = getStrType(tokens[1]);

                if (typeof ms !== "number" || ms < 0) {
                    std.printf("[BSH] invalid wait time number on %s\n", index);
                    std.exit(1);
                }

                os.sleep(ms);
                break;

            //if/else conditions
            case 'if':
                const block = blocks[index]

                if (!block) {
                    std.printf("[BSH] invalid condition syntax on %s\n", index);
                    std.exit(1);
                }

                if (!block.cond()) {
                    index = block.elseIndex !== null
                        ? block.elseIndex + 1
                        : block.endIndex + 1;
                    jumped = true
                }

                break;
            case 'else': {
                const block = blocks[index];

                if (!block) {
                    std.printf("[BSH] invalid condition syntax on %s\n", index);
                    std.exit(1);
                }

                index = block.endIndex + 1;
                jumped = true;
                break;
            }
            case 'while': {
                const block = blocks[index]

                if (!block) {
                    std.printf("[BSH] invalid condition syntax on %s\n", index);
                    std.exit(1);
                }

                if (!block.cond()) {
                    index = block.endIndex + 1
                    jumped = true
                }

                break;
            }
            case 'end':
                const top = functionStack[functionStack.length - 1];
                const blk = blocks[index];

                if (top && top.endIndex === index) {
                    returnFromFn();
                    jumped = true;
                } else if (blk && blk.whileIndex !== undefined) {
                    index = blk.whileIndex;
                    jumped = true;
                }
                break;
            case 'fn':
                index = blocks[index].endIndex + 1;
                jumped = true;
                break;
            case 'return':
                if (functionStack.length === 0) {
                    std.printf("[BSH] return statement outside of function on %s\n", index);
                    std.exit(1);
                }

                const retVal = tokens.length > 1 ? getStrType(tokens[1]) : undefined;
                returnFromFn(retVal);
                jumped = true;
                break;
            case 'exit':
                const code = getStrType(tokens[1])
                std.exit(code)
                break;
            case 'continue': {
                const blk = blocks[index];

                if (!blk) {
                    std.printf("[BSH] continue outside of loop on %s\n", index + 1);
                    std.exit(1);
                }
                index = blk.whileIndex;
                jumped = true;
                break;
            }
            case 'break': {
                const blk = blocks[index];

                if (!blk) {
                    std.printf("[BSH] break outside of loop on %s\n", index + 1);
                    std.exit(1);
                }
                index = blk.endIndex + 1;
                jumped = true;
                break;
            }

            case 'import':
                break;
            default: {
                if (instr.endsWith("--") || instr.endsWith("++")) {
                    const name = instr.slice(0, -2);
                    const cur = lookup(name)
                    if (typeof cur !== "number") {
                        std.printf("[BSH] %s is not a number on %s\n", name, index + 1);
                        std.exit(1);
                    }
                    setVar(name, instr.endsWith("++") ? cur + 1 : cur - 1, false);
                    break;
                }

                const cmd = commands[instr];
                if (cmd) {
                    cmd(...tokens.slice(1).map(getStrType));
                    break;
                }


                const func = functions[instr];
                if (!func) {
                    std.printf("[BSH] unknown syntax on %s\n", index + 1);
                    std.exit(1);
                }
                callFn(instr, tokens.slice(1))
                jumped = true;
            }

        }

        if (!jumped) {
            index++;
        }
    }

}