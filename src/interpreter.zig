const std = @import("std");
const ast = @import("ast.zig");
const env = @import("env.zig");
const value_mod = @import("value.zig");
const Value = value_mod.Value;
const Function = value_mod.Function;
const errors = @import("errors.zig");

//only for tests
const parser_mod = @import("parser.zig");
const native = @import("native.zig");

const max_call_depth = 1000;

pub const RuntimeError = errors.RuntimeError;
pub const Flow = union(enum) {
    normal,
    returned: Value,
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

fn callFunction(func: *Function, arg_exprs: []const *ast.Expr, line: usize, environment: *env.Environment) RuntimeError!Value {
    if (arg_exprs.len != func.params.len) {
        return fail(line, error.WrongArgCount, "expected {d} arguments, got {d}", .{ func.params.len, arg_exprs.len });
    }

    const frame = try environment.allocator.create(env.Environment);
    frame.* = env.Environment.init(environment.allocator, func.closure);
    frame.depth = environment.depth + 1;

    for (func.params, arg_exprs) |param_name, arg_expr| {
        try frame.define(param_name, try eval(arg_expr, environment));
    }

    const flow = try execBlock(func.body, frame);
    return switch (flow) {
        .normal => .null,
        .returned => |val| val,
    };
}

fn callNative(f: value_mod.NativeFn, arg_exprs: []const *ast.Expr, line: usize, environment: *env.Environment) RuntimeError!Value {
    var buf: [8]Value = undefined;
    if (arg_exprs.len > buf.len) {
        return fail(line, error.WrongArgCount, "too many arguments (max {d}), got {d}", .{ buf.len, arg_exprs.len }); // <--- ИЗМЕНЕНО
    }

    for (arg_exprs, 0..) |arg_expr, i| {
        buf[i] = try eval(arg_expr, environment);
    }

    return f(environment.allocator, buf[0..arg_exprs.len]) catch |err| {
        return fail(line, err, "error in native function ({s})", .{@errorName(err)});
    };
}

fn execScoped(stmts: []const ast.Stmt, parent: *env.Environment) RuntimeError!Flow {
    if (!declaresNames(stmts)) return execBlock(stmts, parent);
    const scope = try parent.allocator.create(env.Environment);
    scope.* = env.Environment.init(parent.allocator, parent);
    scope.depth = parent.depth;
    return try execBlock(stmts, scope);
}

pub fn execBlock(stmts: []const ast.Stmt, environment: *env.Environment) RuntimeError!Flow {
    for (stmts) |stmt| {
        const flow = try exec(stmt, environment);
        if (flow == .returned) return flow;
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
            const val = try eval(s.value, environment);
            if (!environment.assign(s.name, val)) {
                return fail(s.line, error.UndefinedVariable, "undefined variable '{s}'", .{s.name});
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
                if (flow == .returned) return flow;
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

    //equal check
    switch (op) {
        .equal => return .{ .boolean = l.equals(r) },
        .not_equal => return .{ .boolean = !l.equals(r) },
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
    var Environment = env.Environment.init(arena.allocator(), null);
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

    var environment = env.Environment.init(arena.allocator(), null);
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
