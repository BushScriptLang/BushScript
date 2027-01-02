const std = @import("std");
const token = @import("token.zig");

//a type for table items
pub const TableItem = union(enum) {
    positional: *Expr,
    named: struct { key: []const u8, value: *Expr },
};

//binary operators
pub const BinaryOp = enum {
    add,
    sub,
    mul,
    div,
    concat,
    equal,
    not_equal,
    less,
    less_equal,
    greater,
    greater_equal,
    and_,
    or_,
};

//unary operators
pub const UnaryOp = enum {
    negate,
    not,
};

pub const Expr = union(enum) {
    number: f64,
    string: []const u8,
    boolean: bool,
    null,
    identifier: struct { name: []const u8, line: usize },
    unary: struct { op: UnaryOp, operand: *Expr, line: usize },
    binary: struct { left: *Expr, op: BinaryOp, right: *Expr, line: usize },
    call: struct { callee: *Expr, args: []*Expr, line: usize },
    table: struct { items: []TableItem, line: usize },
    index: struct { object: *Expr, key: *Expr, line: usize },
};

//functions for test
fn makeNumber(alloc: std.mem.Allocator, value: f64) !*Expr {
    const node = try alloc.create(Expr);
    node.* = .{ .number = value };
    return node;
}

fn makeBinary(alloc: std.mem.Allocator, left: *Expr, op: BinaryOp, right: *Expr) !*Expr {
    const node = try alloc.create(Expr);
    node.* = .{
        .binary = .{
            .left = left,
            .op = op,
            .right = right,
            .line = 1,
        },
    };
    return node;
}

pub const Stmt = union(enum) {
    let: struct { name: []const u8, value: *Expr },
    assign: struct { target: *Expr, value: *Expr, line: usize },
    expression: *Expr,
    if_: struct { condition: *Expr, then_body: []Stmt, else_body: ?[]Stmt },
    while_: struct { condition: *Expr, body: []Stmt },
    function: struct { name: []const u8, params: []const []const u8, body: []Stmt },
    return_: ?*Expr,
    break_,
    continue_,
};

//tests!
test "manual AST: 1 + (2 * 3)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // 2 * 3
    const two = try makeNumber(alloc, 2);
    const three = try makeNumber(alloc, 3);
    const mul_node = try makeBinary(alloc, two, .mul, three);

    // 1 + (2 * 3)
    const one = try makeNumber(alloc, 1);
    const root = try makeBinary(alloc, one, .add, mul_node);

    // 3. structure check
    try std.testing.expectEqual(std.meta.Tag(Expr).binary, std.meta.activeTag(root.*));
    try std.testing.expectEqual(BinaryOp.add, root.binary.op);

    // 1 check
    try std.testing.expectEqual(std.meta.Tag(Expr).number, std.meta.activeTag(root.binary.left.*));
    try std.testing.expectEqual(@as(f64, 1), root.binary.left.number);

    // 2 * 3 check
    try std.testing.expectEqual(std.meta.Tag(Expr).binary, std.meta.activeTag(root.binary.right.*));
    try std.testing.expectEqual(BinaryOp.mul, root.binary.right.binary.op);
}
