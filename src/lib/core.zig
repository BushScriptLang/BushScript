const std = @import("std");
const Value = @import("../value.zig").Value;
const Table = @import("../value.zig").Table;
const Environment = @import("../env.zig").Environment;
const RuntimeError = @import("../errors.zig").RuntimeError;
const util = @import("util.zig");

//NATIVE FUNCTIONS

//log()
fn builtinLog(environment: *Environment, args: []const Value) RuntimeError!Value {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(environment.allocator);

    for (args, 0..) |arg, i| {
        if (i > 0) try out.append(environment.allocator, ' ');
        //convert any language value into a string
        const text = try arg.toStringAlloc(environment.allocator);
        try out.appendSlice(environment.allocator, text);
    }

    try out.append(environment.allocator, '\n');

    try util.stdout_write(environment, out.items);
    return .null;
}

//typeOf()
fn builtinTypeOf(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 1);
    return .{ .string = args[0].typeName() };
}

//lenOf()
fn builtinLenOf(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 1);
    return switch (args[0]) {
        .string => |s| .{ .number = @floatFromInt(s.len) },
        .table => |t| .{ .number = @floatFromInt(t.array.items.len) },
        else => error.TypeMismatch,
    };
}

//Number()
fn builtinNumber(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 1);
    const s = try util.asString(args[0]);
    const parsed = std.fmt.parseFloat(f64, s) catch return .null;
    return .{ .number = parsed };
}

//String()
fn builtinString(environment: *Environment, args: []const Value) RuntimeError!Value {
    try util.expectArgs(args, 1);
    const text = try args[0].toStringAlloc(environment.allocator);
    return .{ .string = text };
}

pub fn registerAll(environment: *Environment) !void {
    try environment.define("log", .{ .native = &builtinLog });
    try environment.define("Number", .{ .native = &builtinNumber });
    try environment.define("String", .{ .native = &builtinString });
    try environment.define("typeOf", .{ .native = &builtinTypeOf });
    try environment.define("lenOf", .{ .native = &builtinLenOf });

    try @import("io.zig").register(environment);
    try @import("math.zig").register(environment);
    try @import("table.zig").register(environment);
}
