const std = @import("std");
const value_mod = @import("../value.zig");
const Value = value_mod.Value;
const Table = value_mod.Table;
const Environment = @import("../env.zig").Environment;
const RuntimeError = @import("../errors.zig").RuntimeError;
const util = @import("util.zig");

//supporting functions
fn parseIndex(v: Value, max_inclusive: usize) RuntimeError!usize {
    const n = try util.asNumber(v);
    if (n < 0 or n != @floor(n) or n > 1e15) return error.InvalidKey;
    const idx: usize = @intFromFloat(n);
    if (idx > max_inclusive) return error.OutOfRange;
    return idx;
}

//TABLE MODULE FUNCTIONS
fn builtinPush(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 2);
    const tbl = try util.asTable(args[0]);
    try tbl.array.append(tbl.allocator, args[1]);
    return .null;
}

fn builtinPop(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 1);
    const tbl = try util.asTable(args[0]);
    if (tbl.array.items.len == 0) return .null;
    return tbl.array.pop().?;
}

fn builtinInsert(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 3);
    const tbl = try util.asTable(args[0]);
    const idx = try parseIndex(args[1], tbl.array.items.len);
    try tbl.array.insert(tbl.allocator, idx, args[2]);
    return .null;
}

fn builtinRemove(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 2);
    const tbl = try util.asTable(args[0]);
    if (tbl.array.items.len == 0) return error.OutOfRange;
    const idx = try parseIndex(args[1], tbl.array.items.len - 1);
    return tbl.array.orderedRemove(idx);
}

//returns a new table containing all string field names.
fn builtinKeys(environment: *Environment, args: []const Value) RuntimeError!Value {
    try util.expectArgs(args, 1);
    const tbl = try util.asTable(args[0]);

    const res = try environment.allocator.create(Table);
    res.* = Table.init(environment.allocator);

    var it = tbl.fields.keyIterator();
    while (it.next()) |key_ptr| {
        try res.array.append(res.allocator, .{ .string = key_ptr.* });
    }

    return .{ .table = res };
}

pub fn register(environment: *Environment) !void {
    _ = try util.defineModule(environment, "table", &.{
        .{ .name = "push", .func = &builtinPush },
        .{ .name = "pop", .func = &builtinPop },
        .{ .name = "insert", .func = &builtinInsert },
        .{ .name = "remove", .func = &builtinRemove },
        .{ .name = "keys", .func = &builtinKeys },
    });
}
