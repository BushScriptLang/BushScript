const std = @import("std");
const Value = @import("value.zig").Value;
const Table = @import("value.zig").Table;
const Environment = @import("env.zig").Environment;
const RuntimeError = @import("errors.zig").RuntimeError;

fn expectArgs(args: []const Value, n: usize) RuntimeError!void {
    if (args.len != n) return error.WrongArgCount;
}

//extracts a table or error
fn asTable(v: Value) RuntimeError!*Table {
    return switch (v) {
        .table => |t| t,
        else => error.TypeMismatch,
    };
}

//extracts a f64 number or error
fn asNumber(v: Value) RuntimeError!f64 {
    return switch (v) {
        .number => |n| n,
        else => error.TypeMismatch,
    };
}

//extracts a string slice or error
fn asString(v: Value) RuntimeError![]const u8 {
    return switch (v) {
        .string => |s| s,
        else => error.TypeMismatch,
    };
}

//NATIVE FUNCTIONS

//log()
fn builtinLog(allocator: std.mem.Allocator, args: []const Value) RuntimeError!Value {
    _ = allocator;
    for (args, 0..) |arg, i| {
        if (i > 0) std.debug.print(" ", .{});
        arg.print();
    }
    std.debug.print("\n", .{});
    return .null;
}

//typeOf()
fn builtinTypeOf(allocator: std.mem.Allocator, args: []const Value) RuntimeError!Value {
    _ = allocator;
    try expectArgs(args, 1);
    return .{ .string = args[0].typeName() };
}

//lenOf()
fn builtinLenOf(allocator: std.mem.Allocator, args: []const Value) RuntimeError!Value {
    _ = allocator;
    try expectArgs(args, 1);
    const s = try asString(args[0]);
    return .{ .number = @floatFromInt(s.len) };
}

//Number()
fn builtinNumber(allocator: std.mem.Allocator, args: []const Value) RuntimeError!Value {
    _ = allocator;
    try expectArgs(args, 1);
    const s = try asString(args[0]);
    const parsed = std.fmt.parseFloat(f64, s) catch return .null;
    return .{ .number = parsed };
}

//String()
fn builtinString(allocator: std.mem.Allocator, args: []const Value) RuntimeError!Value {
    try expectArgs(args, 1);
    return switch (args[0]) {
        .string => |s| .{ .string = s },
        .number => |n| .{ .string = try std.fmt.allocPrint(allocator, "{d}", .{n}) },
        .boolean => |b| .{ .string = if (b) "true" else "false" },
        .null => .{ .string = "null" },
        .function => |f| .{ .string = try std.fmt.allocPrint(allocator, "<fn {s}>", .{f.name}) },
        .native => .{ .string = "<native>" },
        .table => .{ .string = "<table>" },
    };
}

//registers all functions into the root environment
pub fn registerAll(environment: *Environment) !void {
    try environment.define("log", .{ .native = &builtinLog });
    try environment.define("typeOf", .{ .native = &builtinTypeOf });
    try environment.define("lenOf", .{ .native = &builtinLenOf });
    try environment.define("Number", .{ .native = &builtinNumber });
    try environment.define("String", .{ .native = &builtinString });
}
