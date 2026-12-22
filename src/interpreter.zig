const std = @import("std");
const ast = @import("ast.zig");
const env = @import("env.zig");
const value_mod = @import("value.zig");
const Value = value_mod.Value;
const Function = value_mod.Function;

//only for tests
const parser_mod = @import("parser.zig");

const max_call_depth = 1000;

pub const RuntimeError = @import("errors.zig").RuntimeError;
pub const Flow = union(enum) {
    normal,
    returned: Value,
};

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

        .identifier => |name| environment.get(name) orelse error.UndefinedVariable,

        .unary => |u| try evalUnary(u.op, u.operand, environment),
        .binary => |b| try evalBinary(b.left, b.op, b.right, environment),
        .call => |c| try evalCall(c.callee, c.args, environment),
    };
}

pub fn evalCall(callee_expr: *const ast.Expr, arg_exprs: []const *ast.Expr, environment: *env.Environment) RuntimeError!Value {
    if (environment.depth >= max_call_depth) {
        return error.StackOverflow;
    }

    const callee_val = try eval(callee_expr, environment);
    return switch (callee_val) {
        .function => |f| try callFunction(f, arg_exprs, environment),
        .native => |f| try callNative(f, arg_exprs, environment),
        else => error.TypeMismatch,
    };
}

fn callFunction(func: *Function, arg_exprs: []const *ast.Expr, environment: *env.Environment) RuntimeError!Value {
    if (arg_exprs.len != func.params.len) {
        return error.WrongArgCount;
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

fn callNative(f: value_mod.NativeFn, arg_exprs: []const *ast.Expr, environment: *env.Environment) RuntimeError!Value {
    var buf: [8]Value = undefined;
    if (arg_exprs.len > buf.len) {
        return error.WrongArgCount;
    }

    for (arg_exprs, 0..) |arg_expr, i| {
        buf[i] = try eval(arg_expr, environment);
    }

    return f(environment.allocator, buf[0..arg_exprs.len]);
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
                return error.UndefinedVariable;
            }
            return .normal;
        },
        .log => |expr| {
            const val = try eval(expr, environment);
            val.print();
            std.debug.print("\n", .{});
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

fn asNumber(v: Value) RuntimeError!f64 {
    switch (v) {
        .number => |n| return n,
        else => return error.TypeMismatch,
    }
}

//unary operations
fn evalUnary(op: ast.UnaryOp, operand: *const ast.Expr, environment: *env.Environment) RuntimeError!Value {
    const v = try eval(operand, environment);
    return switch (op) {
        .negate => .{ .number = -(try asNumber(v)) },
        .not => .{ .boolean = !v.isTruthy() },
    };
}

//binary operations
fn evalBinary(left: *const ast.Expr, op: ast.BinaryOp, right: *const ast.Expr, environment: *env.Environment) RuntimeError!Value {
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

    const a = try asNumber(l);
    const b = try asNumber(r);

    //main operators
    return switch (op) {
        .add => .{ .number = a + b },
        .sub => .{ .number = a - b },
        .mul => .{ .number = a * b },
        .div => {
            if (b == 0) return error.DivisionByZero;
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

test "execution: functions, recursion, return, closures, and stack overflow" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    // "fn add(a, b) return a + b end let r = add(1, 2)" -> r == 3
    {
        var environment = env.Environment.init(arena.allocator(), null);
        defer environment.deinit();

        try runSource(&arena, &environment, "fn add(a, b) return a + b end let r = add(1, 2)");
        try std.testing.expect(environment.get("r").?.equals(.{ .number = 3 }));
    }

    // Recursive factorial -> fact(5) == 120
    {
        var environment = env.Environment.init(arena.allocator(), null);
        defer environment.deinit();

        try runSource(&arena, &environment, "fn fact(n) if (n <= 1) return 1 end return n * fact(n - 1) end let r = fact(5)");
        try std.testing.expect(environment.get("r").?.equals(.{ .number = 120 }));
    }

    // Function without return evaluates to null
    {
        var environment = env.Environment.init(arena.allocator(), null);
        defer environment.deinit();

        try runSource(&arena, &environment, "fn f() end let r = f()");
        try std.testing.expect(environment.get("r").?.equals(.null));
    }

    // Return from inside a while loop -> r == 3
    {
        var environment = env.Environment.init(arena.allocator(), null);
        defer environment.deinit();

        try runSource(&arena, &environment, "fn f() let i = 0 while (true) i = i + 1 if (i == 3) return i end end end let r = f()");
        try std.testing.expect(environment.get("r").?.equals(.{ .number = 3 }));
    }

    // Closure counter -> r == 2
    {
        var environment = env.Environment.init(arena.allocator(), null);
        defer environment.deinit();

        const code =
            \\fn make()
            \\    let c = 0
            \\    fn inc()
            \\        c = c + 1
            \\        return c
            \\    end
            \\    return inc
            \\end
            \\let counter = make()
            \\counter()
            \\let r = counter()
        ;
        try runSource(&arena, &environment, code);
        try std.testing.expect(environment.get("r").?.equals(.{ .number = 2 }));
    }

    // Runtime errors: WrongArgCount and TypeMismatch
    {
        var environment = env.Environment.init(arena.allocator(), null);
        defer environment.deinit();

        try std.testing.expectError(error.WrongArgCount, runSource(&arena, &environment, "fn f() end f(1)"));
        try std.testing.expectError(error.TypeMismatch, runSource(&arena, &environment, "5()"));
    }

    // Stack overflow protection on infinite recursion
    {
        var environment = env.Environment.init(arena.allocator(), null);
        defer environment.deinit();

        try std.testing.expectError(error.StackOverflow, runSource(&arena, &environment, "fn f() f() end f()"));
    }
}
