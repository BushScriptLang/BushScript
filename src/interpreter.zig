const std = @import("std");
const ast = @import("ast.zig");
const env = @import("env.zig");
const value_mod = @import("value.zig");

const errors = @import("errors.zig");

//only for tests
const parser_mod = @import("parser.zig");
const native = @import("lib/core.zig");

//imported types
const Value = value_mod.Value;
const Table = value_mod.Table;
const Function = value_mod.Function;

const max_call_depth = 1000;

pub const RuntimeError = errors.RuntimeError;
pub const Flow = union(enum) {
    normal,
    returned: Value,
    break_,
    continue_,
};

fn fail(line: usize, err: RuntimeError, comptime fmt: []const u8, args: anytype) RuntimeError {
    errors.diagnostic.set(line, fmt, args);
    return err;
}

fn declaresNames(stmts: []const ast.Stmt) bool {
    for (stmts) |stmt| {
        switch (stmt) {
            .let, .function => return true,
            else => {},
        }
    }
    return false;
}

pub fn eval(expr: *const ast.Expr, environment: *env.Environment) RuntimeError!Value {
    return switch (expr.*) {
        .string => |s| .{ .string = s },
        .boolean => |b| .{ .boolean = b },
        .number => |n| .{ .number = n },
        .null => .null,
        .table => |t| try evalTable(t.items, environment),
        .index => |ix| try evalIndex(ix.object, ix.key, ix.line, environment),

        .identifier => |id| environment.get(id.name) orelse return fail(
            id.line,
            error.UndefinedVariable,
            "undefined variable '{s}'",
            .{id.name},
        ),

        .unary => |u| try evalUnary(u.op, u.operand, u.line, environment),
        .binary => |b| try evalBinary(b.left, b.op, b.right, b.line, environment),
        .call => |c| try evalCall(c.callee, c.args, c.line, environment),
    };
}

pub fn evalCall(callee_expr: *const ast.Expr, arg_exprs: []const *ast.Expr, line: usize, environment: *env.Environment) RuntimeError!Value {
    if (environment.depth >= max_call_depth) {
        return fail(line, error.StackOverflow, "stack overflow", .{}); //
    }

    const callee_val = try eval(callee_expr, environment);
    return switch (callee_val) {
        .function => |f| try callFunction(f, arg_exprs, line, environment),
        .native => |f| try callNative(f, arg_exprs, line, environment),
        else => fail(line, error.TypeMismatch, "cannot call {s}", .{callee_val.typeName()}),
    };
}

fn evalTable(items: []const ast.TableItem, environment: *env.Environment) RuntimeError!Value {
    const table = try environment.allocator.create(Table);
    table.* = Table.init(environment.allocator);

    for (items) |item| {
        switch (item) {
            .positional => |expr| {
                const val = try eval(expr, environment);
                try table.array.append(table.allocator, val);
            },
            .named => |entry| {
                const val = try eval(entry.value, environment);
                try table.set(.{ .string = entry.key }, val);
            },
        }
    }

    return .{ .table = table };
}

fn evalIndex(obj_expr: *const ast.Expr, key_expr: *const ast.Expr, line: usize, environment: *env.Environment) RuntimeError!Value {
    const obj_val = try eval(obj_expr, environment);
    const key_val = try eval(key_expr, environment);

    const table = switch (obj_val) {
        .table => |t| t,
        else => return fail(line, error.TypeMismatch, "cannot index {s}", .{obj_val.typeName()}),
    };

    return table.get(key_val);
}

fn callFunction(func: *Function, arg_exprs: []const *ast.Expr, line: usize, environment: *env.Environment) RuntimeError!Value {
    if (arg_exprs.len != func.params.len) {
        return fail(line, error.WrongArgCount, "expected {d} arguments, got {d}", .{ func.params.len, arg_exprs.len });
    }

    const frame = try environment.allocator.create(env.Environment);
    frame.* = env.Environment.init(environment.allocator, environment.io, func.closure);
    frame.depth = environment.depth + 1;

    for (func.params, arg_exprs) |param_name, arg_expr| {
        try frame.define(param_name, try eval(arg_expr, environment));
    }

    const flow = try execBlock(func.body, frame);
    return switch (flow) {
        .normal => .null,
        .returned => |val| val,
        .break_, .continue_ => unreachable,
    };
}

fn callNative(f: value_mod.NativeFn, arg_exprs: []const *ast.Expr, line: usize, environment: *env.Environment) RuntimeError!Value {
    var buf: [8]Value = undefined;
    if (arg_exprs.len > buf.len) {
        return fail(line, error.WrongArgCount, "too many arguments (max {d}), got {d}", .{ buf.len, arg_exprs.len });
    }

    for (arg_exprs, 0..) |arg_expr, i| {
        buf[i] = try eval(arg_expr, environment);
    }

    return f(environment, buf[0..arg_exprs.len]) catch |err| {
        return fail(line, err, "error in native function ({s})", .{@errorName(err)});
    };
}

fn execScoped(stmts: []const ast.Stmt, parent: *env.Environment) RuntimeError!Flow {
    if (!declaresNames(stmts)) return execBlock(stmts, parent);
    const scope = try parent.allocator.create(env.Environment);
    scope.* = env.Environment.init(parent.allocator, parent.io, parent);
    scope.depth = parent.depth;
    return try execBlock(stmts, scope);
}

pub fn execBlock(stmts: []const ast.Stmt, environment: *env.Environment) RuntimeError!Flow {
    for (stmts) |stmt| {
        const flow = try exec(stmt, environment);
        if (flow != .normal) return flow;
    }
    return .normal;
}

pub fn exec(stmt: ast.Stmt, environment: *env.Environment) RuntimeError!Flow {
    switch (stmt) {
        //variables declaration
        .let => |s| {
            const val = try eval(s.value, environment);
            try environment.define(s.name, val);
            return .normal;
        },
        //assign a value for variable
        .assign => |s| {
            switch (s.target.*) {
                .identifier => |id| {
                    const val = try eval(s.value, environment);
                    if (!environment.assign(id.name, val)) {
                        return fail(s.line, error.UndefinedVariable, "undefined variable '{s}'", .{id.name});
                    }
                },
                .index => |ix| {
                    const obj_val = try eval(ix.object, environment);
                    const key_val = try eval(ix.key, environment);
                    const val = try eval(s.value, environment);

                    const table = switch (obj_val) {
                        .table => |t| t,
                        else => return fail(ix.line, error.TypeMismatch, "cannot index {s}", .{obj_val.typeName()}),
                    };

                    table.set(key_val, val) catch |err| switch (err) {
                        error.InvalidKey => return fail(ix.line, err, "table key must be a string or an integer", .{}),
                        error.OutOfRange => return fail(ix.line, err, "index out of range (use the next free index to append)", .{}),
                        else => return err,
                    };
                },
                else => unreachable,
            }
            return .normal;
        },
        .expression => |expr| {
            _ = try eval(expr, environment);
            return .normal;
        },
        .if_ => |s| {
            const cond = try eval(s.condition, environment);
            if (cond.isTruthy()) {
                return try execScoped(s.then_body, environment);
            } else if (s.else_body) |body| {
                return try execScoped(body, environment);
            }
            return .normal;
        },
        .while_ => |s| {
            while ((try eval(s.condition, environment)).isTruthy()) {
                const flow = try execScoped(s.body, environment);
                switch (flow) {
                    .normal, .continue_ => {},
                    .break_ => break,
                    .returned => return flow,
                }
            }
            return .normal;
        },
        .function => |s| {
            const func = try environment.allocator.create(Function);
            func.* = .{
                .name = s.name,
                .params = s.params,
                .body = s.body,
                .closure = environment,
            };

            try environment.define(s.name, .{ .function = func });
            return .normal;
        },
        .return_ => |expr_opt| {
            if (expr_opt) |expr| {
                return .{ .returned = try eval(expr, environment) };
            }
            return .{ .returned = .null };
        },
        .break_ => return .break_,
        .continue_ => return .continue_,
    }
}

fn asNumber(v: Value, line: usize) RuntimeError!f64 {
    return switch (v) {
        .number => |n| return n,
        else => fail(line, error.TypeMismatch, "expected number, got {s}", .{v.typeName()}),
    };
}

//unary operations
fn evalUnary(op: ast.UnaryOp, operand: *const ast.Expr, line: usize, environment: *env.Environment) RuntimeError!Value {
    const v = try eval(operand, environment);
    return switch (op) {
        .negate => .{ .number = -(try asNumber(v, line)) },
        .not => .{ .boolean = !v.isTruthy() },
    };
}

//binary operations
fn evalBinary(left: *const ast.Expr, op: ast.BinaryOp, right: *const ast.Expr, line: usize, environment: *env.Environment) RuntimeError!Value {
    const l = try eval(left, environment);

    switch (op) {
        .and_ => {
            if (!l.isTruthy()) return l;
            return try eval(right, environment);
        },
        .or_ => {
            if (l.isTruthy()) return l;
            return try eval(right, environment);
        },
        else => {},
    }

    const r = try eval(right, environment);

    //fast path for numeric binary operations
    if (l == .number and r == .number) {
        const a = l.number;
        const b = r.number;
        switch (op) {
            .add => return .{ .number = a + b },
            .sub => return .{ .number = a - b },
            .mul => return .{ .number = a * b },
            .less => return .{ .boolean = a < b },
            .less_equal => return .{ .boolean = a <= b },
            .greater => return .{ .boolean = a > b },
            .greater_equal => return .{ .boolean = a >= b },
            .equal => return .{ .boolean = a == b },
            .not_equal => return .{ .boolean = a != b },
            else => {},
        }
    }

    //equal check
    switch (op) {
        .equal => return .{ .boolean = l.equals(r) },
        .not_equal => return .{ .boolean = !l.equals(r) },
        .concat => {
            //type check
            if (l != .string and l != .number) {
                return fail(line, error.TypeMismatch, "cannot concatenate {s}", .{l.typeName()});
            }
            if (r != .string and r != .number) {
                return fail(line, error.TypeMismatch, "cannot concatenate {s}", .{r.typeName()});
            }
            const ls = try l.toStringAlloc(environment.allocator);
            const rs = try r.toStringAlloc(environment.allocator);
            const joined = try std.mem.concat(environment.allocator, u8, &.{ ls, rs });
            return .{ .string = joined };
        },
        else => {},
    }

    if (op == .add and (l != .number or r != .number)) {
        return fail(line, error.TypeMismatch, "cannot use '+' on {s} and {s}", .{ l.typeName(), r.typeName() });
    }

    const a = try asNumber(l, line);
    const b = try asNumber(r, line);

    //main operators
    return switch (op) {
        .add => .{ .number = a + b },
        .sub => .{ .number = a - b },
        .mul => .{ .number = a * b },
        .div => {
            if (b == 0) return fail(line, error.DivisionByZero, "division by zero", .{});
            return .{ .number = a / b };
        },
        .less => .{ .boolean = a < b },
        .less_equal => .{ .boolean = a <= b },
        .greater => .{ .boolean = a > b },
        .greater_equal => .{ .boolean = a >= b },
        else => unreachable,
    };
}

fn runSource(arena: *std.heap.ArenaAllocator, Environment: *env.Environment, source: []const u8) !void {
    var parser = parser_mod.Parser.init(arena.allocator(), source);
    const program = try parser.parseProgram();
    _ = try execBlock(program, Environment);
}

//tests and support functions for it
fn evalSource(arena: *std.heap.ArenaAllocator, source: []const u8) !Value {
    var Environment = env.Environment.init(arena.allocator(), std.testing.io, null);
    defer Environment.deinit();
    var parser = parser_mod.Parser.init(arena.allocator(), source);
    const expr = try parser.parseExpression();
    return eval(expr, &Environment);
}

test "evaluation: arithmetic, precedence, and associativity" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try std.testing.expect((try evalSource(&arena, "1 + 2 * 3")).equals(.{ .number = 7 }));
    try std.testing.expect((try evalSource(&arena, "10 - 4 - 3")).equals(.{ .number = 3 }));
    try std.testing.expect((try evalSource(&arena, "(1 + 2) * 3")).equals(.{ .number = 9 }));
    try std.testing.expect((try evalSource(&arena, "-(2 + 3)")).equals(.{ .number = -5 }));
}

test "evaluation: truthiness and unary not" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try std.testing.expect((try evalSource(&arena, "!null")).equals(.{ .boolean = true }));
    try std.testing.expect((try evalSource(&arena, "!0")).equals(.{ .boolean = false }));
}

test "evaluation: comparisons and equality" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try std.testing.expect((try evalSource(&arena, "1 < 2")).equals(.{ .boolean = true }));
    try std.testing.expect((try evalSource(&arena, "2 <= 1")).equals(.{ .boolean = false }));
    try std.testing.expect((try evalSource(&arena, "3 == 3")).equals(.{ .boolean = true }));
    try std.testing.expect((try evalSource(&arena, "\"a\" == \"a\"")).equals(.{ .boolean = true }));
    try std.testing.expect((try evalSource(&arena, "1 == \"1\"")).equals(.{ .boolean = false }));
}

test "evaluation: logical operators and short-circuiting" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try std.testing.expect((try evalSource(&arena, "null or 5")).equals(.{ .number = 5 }));
    try std.testing.expect((try evalSource(&arena, "3 and 4")).equals(.{ .number = 4 }));
    try std.testing.expect((try evalSource(&arena, "false and 1")).equals(.{ .boolean = false }));

    try std.testing.expect((try evalSource(&arena, "false and (1 + \"a\")")).equals(.{ .boolean = false }));
    try std.testing.expectError(error.TypeMismatch, evalSource(&arena, "true and (1 + \"a\")"));
}

test "evaluation: runtime errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try std.testing.expectError(error.DivisionByZero, evalSource(&arena, "1 / 0"));
    try std.testing.expectError(error.UndefinedVariable, evalSource(&arena, "x"));
    try std.testing.expectError(error.TypeMismatch, evalSource(&arena, "1 + true"));
}

test "execution: diagnostic line numbers and messages" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var environment = env.Environment.init(arena.allocator(), std.testing.io, null);
    defer environment.deinit();
    try native.registerAll(&environment);

    //typeMismatch on line 2
    errors.diagnostic.clear();
    try std.testing.expectError(error.TypeMismatch, runSource(&arena, &environment, "let a = 1\nlet b = a + true"));
    try std.testing.expectEqual(@as(usize, 2), errors.diagnostic.line);

    //divisionByZero on line 3
    errors.diagnostic.clear();
    try std.testing.expectError(error.DivisionByZero, runSource(&arena, &environment, "\n\nlet x = 1 / 0"));
    try std.testing.expectEqual(@as(usize, 3), errors.diagnostic.line);

    //undefinedVariable includes variable name 'foo' in diagnostic message
    errors.diagnostic.clear();
    try std.testing.expectError(error.UndefinedVariable, runSource(&arena, &environment, "log(foo)"));
    try std.testing.expect(std.mem.indexOf(u8, errors.diagnostic.message(), "foo") != null);

    //error inside a function points to the line inside the function, not the call site
    errors.diagnostic.clear();
    const fn_code =
        \\fn broken()
        \\    let x = 10
        \\    return x / 0
        \\end
        \\broken()
    ;
    try std.testing.expectError(error.DivisionByZero, runSource(&arena, &environment, fn_code));
    try std.testing.expectEqual(@as(usize, 3), errors.diagnostic.line);
}

test "execution: tables, indexing, methods, push, and math module" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var environment = env.Environment.init(arena.allocator(), std.testing.io, null);
    defer environment.deinit();
    try native.registerAll(&environment);

    // Array indexing, named fields, mutation, and nested tables
    try runSource(&arena, &environment,
        \\let t1 = { 10, 20, 30 }
        \\let r1 = t1[1]
        \\let t2 = { a = 1, b = 2 }
        \\let r2 = t2.a + t2.b
        \\let t3 = {}
        \\t3.x = 5
        \\let r3 = t3.x
        \\t3[0] = 7
        \\t3[1] = 8
        \\let r4 = t3[1]
        \\let t4 = { a = { b = 3 } }
        \\let r5 = t4.a.b
    );
    try std.testing.expect(environment.get("r1").?.equals(.{ .number = 20 }));
    try std.testing.expect(environment.get("r2").?.equals(.{ .number = 3 }));
    try std.testing.expect(environment.get("r3").?.equals(.{ .number = 5 }));
    try std.testing.expect(environment.get("r4").?.equals(.{ .number = 8 }));
    try std.testing.expect(environment.get("r5").?.equals(.{ .number = 3 }));

    // Reference semantics, missing keys, functions in tables, and equality
    try runSource(&arena, &environment,
        \\let a = {}
        \\let b = a
        \\b.x = 1
        \\let r_ref = a.x
        \\let r_miss = a.missing
        \\let r_float = a[1.5]
        \\fn f() return 5 end
        \\let tf = {}
        \\tf.f = f
        \\let r_fn = tf.f()
        \\let r_eq1 = a == a
        \\let r_eq2 = {} == {}
    );
    try std.testing.expect(environment.get("r_ref").?.equals(.{ .number = 1 }));
    try std.testing.expect(environment.get("r_miss").?.equals(.null));
    try std.testing.expect(environment.get("r_float").?.equals(.null));
    try std.testing.expect(environment.get("r_fn").?.equals(.{ .number = 5 }));
    try std.testing.expect(environment.get("r_eq1").?.equals(.{ .boolean = true }));
    try std.testing.expect(environment.get("r_eq2").?.equals(.{ .boolean = false }));
}

test "execution: stdlib modules (math, table, io)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var environment = env.Environment.init(arena.allocator(), std.testing.io, null);
    defer environment.deinit();
    try native.registerAll(&environment);

    //math module functions and constants
    try runSource(&arena, &environment,
        \\let r_sqrt = math.sqrt(16)
        \\let r_max = math.max(2, 7)
        \\let r_min = math.min(2, 7)
        \\let r_pow = math.pow(2, 3)
        \\let r_pi = math.pi > 3
    );
    try std.testing.expect(environment.get("r_sqrt").?.equals(.{ .number = 4 }));
    try std.testing.expect(environment.get("r_max").?.equals(.{ .number = 7 }));
    try std.testing.expect(environment.get("r_min").?.equals(.{ .number = 2 }));
    try std.testing.expect(environment.get("r_pow").?.equals(.{ .number = 8 }));
    try std.testing.expect(environment.get("r_pi").?.equals(.{ .boolean = true }));

    //table module: push, pop, insert, remove, keys
    try runSource(&arena, &environment,
        \\let t = {}
        \\table.push(t, 5)
        \\table.push(t, 6)
        \\let r_push = t[1]
        \\let r_pop = table.pop(t)
        \\let t2 = { 1, 3 }
        \\table.insert(t2, 1, 2)
        \\let r_ins = t2[1]
        \\let r_ins_len = lenOf(t2)
        \\let t3 = { 1, 2, 3 }
        \\let r_rem = table.remove(t3, 0)
        \\let r_rem_first = t3[0]
        \\let k = table.keys({ a = 1 })
        \\let r_key = k[0]
    );
    try std.testing.expect(environment.get("r_push").?.equals(.{ .number = 6 }));
    try std.testing.expect(environment.get("r_pop").?.equals(.{ .number = 6 }));
    try std.testing.expect(environment.get("r_ins").?.equals(.{ .number = 2 }));
    try std.testing.expect(environment.get("r_ins_len").?.equals(.{ .number = 3 }));
    try std.testing.expect(environment.get("r_rem").?.equals(.{ .number = 1 }));
    try std.testing.expect(environment.get("r_rem_first").?.equals(.{ .number = 2 }));
    try std.testing.expectEqualStrings("a", environment.get("r_key").?.string);

    //module errors and module shadowing
    try std.testing.expectError(error.TypeMismatch, runSource(&arena, &environment, "table.push(5, 1)"));
    try std.testing.expectError(error.TypeMismatch, runSource(&arena, &environment, "math.sqrt(\"a\")"));
    try std.testing.expectError(error.OutOfRange, runSource(&arena, &environment, "table.remove({}, 0)"));
    try std.testing.expectError(error.TypeMismatch, runSource(&arena, &environment, "math.nosuch(1)"));

    try runSource(&arena, &environment, "let math = 5 let r_shadow = math");
    try std.testing.expect(environment.get("r_shadow").?.equals(.{ .number = 5 }));
}

test "execution: string concatenation (..)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var environment = env.Environment.init(arena.allocator(), std.testing.io, null);
    defer environment.deinit();

    try runSource(&arena, &environment,
        \\let r1 = "a" .. "b"
        \\let r2 = "n=" .. 5
        \\let r3 = "a" .. "b" .. "c"
        \\let r4 = 1 + 2 .. ""
    );
    try std.testing.expectEqualStrings("ab", environment.get("r1").?.string);
    try std.testing.expectEqualStrings("n=5", environment.get("r2").?.string);
    try std.testing.expectEqualStrings("abc", environment.get("r3").?.string);
    try std.testing.expectEqualStrings("3", environment.get("r4").?.string);

    // Concatenating boolean or null returns TypeMismatch
    try std.testing.expectError(error.TypeMismatch, runSource(&arena, &environment, "let r = \"x\" .. true"));
    try std.testing.expectError(error.TypeMismatch, runSource(&arena, &environment, "let r = null .. \"x\""));
}
