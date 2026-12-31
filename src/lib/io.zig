const std = @import("std");
const Value = @import("../value.zig").Value;
const Environment = @import("../env.zig").Environment;
const RuntimeError = @import("../errors.zig").RuntimeError;
const util = @import("util.zig");

var stdin_buf: [4096]u8 = undefined;
var stdin_reader: ?std.Io.File.Reader = null;

pub fn builtinWrite(environment: *Environment, args: []const Value) RuntimeError!Value {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(environment.allocator);

    for (args) |arg| {
        const text = try arg.toStringAlloc(environment.allocator);
        try out.appendSlice(environment.allocator, text);
    }

    try util.stdout_write(environment, out.items);
    return .null;
}

fn builtinRead(environment: *Environment, args: []const Value) RuntimeError!Value {
    try util.expectArgs(args, 0);

    if (stdin_reader == null) {
        stdin_reader = std.Io.File.stdin().reader(environment.io, &stdin_buf);
    }
    const reader = &stdin_reader.?.interface;

    const line = reader.takeDelimiterExclusive('\n') catch |err| switch (err) {
        error.EndOfStream => return .null,
        else => return error.IoError,
    };

    //consume the trailing '\n' if present
    if (reader.peekByte()) |b| {
        if (b == '\n') reader.toss(1);
    } else |_| {}

    const trimmed = std.mem.trimEnd(u8, line, "\r");
    const copy = try environment.allocator.dupe(u8, trimmed);
    return .{ .string = copy };
}

pub fn register(environment: *Environment) !void {
    _ = try util.defineModule(environment, "io", &.{
        .{ .name = "write", .func = &builtinWrite },
        .{ .name = "read", .func = &builtinRead },
    });
}
