const std = @import("std");
const Value = @import("../value.zig").Value;
const Table = @import("../value.zig").Table;
const NativeFn = @import("../value.zig").NativeFn;
const Environment = @import("../env.zig").Environment;
const RuntimeError = @import("../errors.zig").RuntimeError;

pub fn expectArgs(args: []const Value, n: usize) RuntimeError!void {
    if (args.len != n) return error.WrongArgCount;
}

//extracts a table or error
pub fn asTable(v: Value) RuntimeError!*Table {
    return switch (v) {
        .table => |t| t,
        else => error.TypeMismatch,
    };
}

//extracts a f64 number or error
pub fn asNumber(v: Value) RuntimeError!f64 {
    return switch (v) {
        .number => |n| n,
        else => error.TypeMismatch,
    };
}

//extracts a string slice or error
pub fn asString(v: Value) RuntimeError![]const u8 {
    return switch (v) {
        .string => |s| s,
        else => error.TypeMismatch,
    };
}

pub fn stdout_write(environment: *Environment, bytes: []const u8) RuntimeError!void {
    std.Io.File.stdout().writeStreamingAll(environment.io, bytes) catch return error.IoError;
}

pub const Entry = struct {
    name: []const u8,
    func: NativeFn,
};

pub fn defineModule(environment: *Environment, name: []const u8, entries: []const Entry) !*Table {
    const allocator = environment.allocator;
    const table = try allocator.create(Table);
    table.* = Table.init(allocator);

    for (entries) |entry| {
        try table.set(.{ .string = entry.name }, .{ .native = entry.func });
    }

    try environment.define(name, .{ .table = table });
    return table;
}
