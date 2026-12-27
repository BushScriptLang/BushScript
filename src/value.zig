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

fn indexFromNum(n: f64) ?usize {
    if (n < 0 or n != @floor(n) or n > 1e15) return null;
    const i: usize = @intFromFloat(n);
    return i;
}

//table type
pub const Table = struct {
    allocator: std.mem.Allocator,
    array: std.ArrayList(Value),
    fields: std.StringHashMap(Value),

    //init func
    pub fn init(allocator: std.mem.Allocator) Table {
        return .{
            .allocator = allocator,
            .array = .empty,
            .fields = std.StringHashMap(Value).init(allocator),
        };
    }

    //a function to retrieve a value from a table by key name
    pub fn get(self: *const Table, key: Value) Value {
        return switch (key) {
            .number => |n| {
                const idx = indexFromNum(n) orelse return .null;
                if (idx < self.array.items.len) {
                    return self.array.items[idx];
                }
                return .null;
            },
            .string => |s| self.fields.get(s) orelse .null,
            else => null,
        };
    }

    //function to set the value of a key
    pub fn set(self: *Table, key: Value, value: Value) RuntimeError!void {
        switch (key) {
            .number => |n| {
                const idx = indexFromNum(n) orelse return RuntimeError.InvalidKey;
                const len = self.array.items.len;

                if (idx < len) {
                    self.array.items[idx] = value;
                } else if (idx == len) {
                    try self.array.append(self.allocator, value);
                } else {
                    return RuntimeError.OutOfMemory;
                }
            },
            .string => |s| {
                if (value == .null) {
                    _ = self.fields.remove(s);
                } else {
                    try self.fields.put(s, value);
                }
            },
            else => return RuntimeError.InvalidKey,
        }
    }
};

pub const Value = union(enum) {
    number: f64,
    string: []const u8,
    boolean: bool,
    null,
    function: *Function,
    native: NativeFn,
    table: *Table,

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
            .table => |val| val == b.table,
        };
    }

    pub fn typeName(self: Value) []const u8 {
        return switch (self) {
            .number => "number",
            .string => "string",
            .boolean => "boolean",
            .null => "null",
            .function, .native => "function",
            .table => "table",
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
            .table => std.debug.print("<table>", .{}),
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

test "Table: array, fields, deletion, and key errors" {
    var t = Table.init(std.testing.allocator);
    defer t.array.deinit(t.allocator);
    defer t.fields.deinit();

    //array indices 0, 1
    try t.set(.{ .number = 0 }, .{ .number = 10 });
    try t.set(.{ .number = 1 }, .{ .number = 20 });
    try std.testing.expect(t.get(.{ .number = 0 }).equals(.{ .number = 10 }));
    try std.testing.expect(t.get(.{ .number = 1 }).equals(.{ .number = 20 }));

    //string fields
    try t.set(.{ .string = "name" }, .{ .string = "Bush" });
    try std.testing.expect(t.get(.{ .string = "name" }).equals(.{ .string = "Bush" }));

    //missing keys return null
    try std.testing.expect(t.get(.{ .number = 99 }).equals(.null));
    try std.testing.expect(t.get(.{ .string = "missing" }).equals(.null));

    //indexOutOfRange when skipping indices
    try std.testing.expectError(error.IndexOutOfRange, t.set(.{ .number = 5 }, .{ .number = 50 }));

    //invalidKey for negative, float, and boolean keys
    try std.testing.expectError(error.InvalidKey, t.set(.{ .number = -1 }, .{ .number = 1 }));
    try std.testing.expectError(error.InvalidKey, t.set(.{ .number = 1.5 }, .{ .number = 1 }));
    try std.testing.expectError(error.InvalidKey, t.set(.{ .boolean = true }, .{ .number = 1 }));

    //setting string field to null removes it
    try t.set(.{ .string = "name" }, .null);
    try std.testing.expect(t.get(.{ .string = "name" }).equals(.null));
    try std.testing.expectEqual(@as(usize, 0), t.fields.count());
}
