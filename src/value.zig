const std = @import("std");
const ast = @import("ast.zig");
const Environment = @import("env.zig").Environment;
const RuntimeError = @import("errors.zig").RuntimeError;

//type for native functions
pub const NativeFn = *const fn (allocator: std.mem.Allocator, args: []const Value) RuntimeError!Value;

pub const Function = struct {
    name: []const u8,
    params: []const []const u8,
    body: []const ast.Stmt,
    closure: *Environment,
};

pub const Value = union(enum) {
    number: f64,
    string: []const u8,
    boolean: bool,
    null,
    function: *Function,
    native: NativeFn,

    //function for checking value truthy
    pub fn isTruthy(self: Value) bool {
        return switch (self) {
            .null => false,
            .boolean => |b| b,
            else => true,
        };
    }

    //function for checking values equally
    pub fn equals(a: Value, b: Value) bool {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) {
            return false;
        }

        //if the types are the same
        return switch (a) {
            .null => true,
            .string => |val| std.mem.eql(u8, val, b.string),
            .number => |val| val == b.number,
            .boolean => |val| val == b.boolean,
            .function => |val| val == b.function,
            .native => |val| val == b.native,
        };
    }

    pub fn typeName(self: Value) []const u8 {
        return switch (self) {
            .number => "number",
            .string => "string",
            .boolean => "boolean",
            .null => "null",
            .function, .native => "function",
        };
    }

    pub fn print(self: Value) void {
        switch (self) {
            .number => |n| std.debug.print("{d}", .{n}),
            .string => |s| std.debug.print("{s}", .{s}),
            .boolean => |b| std.debug.print("{s}", .{if (b) "true" else "false"}),
            .null => std.debug.print("null\n", .{}),
            .function => |f| std.debug.print("<fn {s}>", .{f.name}),
            .native => std.debug.print("<native>", .{}),
        }
    }
};

//tests!
test "Value.isTruthy" {
    const expect = std.testing.expect;

    try expect(!(Value{ .null = {} }).isTruthy());
    try expect(!(Value{ .boolean = false }).isTruthy());
    try expect((Value{ .boolean = true }).isTruthy());

    try expect((Value{ .number = 0 }).isTruthy());
    try expect((Value{ .number = 42.5 }).isTruthy());
    try expect((Value{ .string = "" }).isTruthy());
    try expect((Value{ .string = "hello" }).isTruthy());
}

test "Value.equals" {
    const expect = std.testing.expect;

    try expect((Value{ .null = {} }).equals(.null));
    try expect((Value{ .boolean = true }).equals(.{ .boolean = true }));
    try expect(!(Value{ .boolean = true }).equals(.{ .boolean = false }));
    try expect((Value{ .number = 10.5 }).equals(.{ .number = 10.5 }));
    try expect(!(Value{ .number = 10.5 }).equals(.{ .number = 20.0 }));

    const buf1 = "hello".*;
    const buf2 = "hello".*;
    const s1 = Value{ .string = &buf1 };
    const s2 = Value{ .string = &buf2 };
    const s3 = Value{ .string = "world" };

    try expect(s1.equals(s2));
    try expect(!s1.equals(s3));

    try expect(!(Value{ .number = 0 }).equals(.{ .boolean = false }));
    try expect(!(Value{ .number = 1 }).equals(.{ .boolean = true }));
    try expect(!(Value{ .string = "" }).equals(.null));
    try expect(!(Value{ .string = "123" }).equals(.{ .number = 123 }));
}
