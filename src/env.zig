const std = @import("std");
const Value = @import("value.zig").Value;

pub const Environment = struct {
    allocator: std.mem.Allocator,
    //hash-table for variables
    values: std.StringHashMap(Value),

    io: std.Io,

    parent: ?*Environment,
    depth: usize = 0,

    //new environment
    pub fn init(allocator: std.mem.Allocator, io: std.Io, parent: ?*Environment) Environment {
        return .{
            .allocator = allocator,
            .io = io,
            .values = std.StringHashMap(Value).init(allocator),
            .parent = parent,
            .depth = if (parent) |p| p.depth else 0,
        };
    }

    //frees the memory occupied by the hash table(called when going out of scope)
    pub fn deinit(self: *Environment) void {
        self.values.deinit();
    }

    //declares a new variable in the current scope,if a variable with that name already exists in the current scope, it will be overwritten; if it exists in a parent scope, a local variable will be created that shadows the one in the parent scope.
    pub fn define(self: *Environment, name: []const u8, value: Value) !void {
        try self.values.put(name, value);
    }

    //searches for a variable's value by name
    pub fn get(self: *Environment, name: []const u8) ?Value {
        var current: ?*Environment = self;

        while (current) |env| {
            if (env.values.get(name)) |val| {
                return val;
            }
            current = env.parent;
        }
        return null;
    }

    //assigns a new value to an existing variable.
    pub fn assign(self: *Environment, name: []const u8, value: Value) bool {
        var current: ?*Environment = self;

        while (current) |env| {
            if (env.values.getPtr(name)) |ptr| {
                ptr.* = value;
                return true;
            }
            current = env.parent;
        }
        return false;
    }
};

//tests!
test "Env: define and get" {
    var env = Environment.init(std.testing.allocator, std.testing.io, null);
    defer env.deinit();

    try env.define("x", .{ .number = 42 });
    const val = env.get("x") orelse return error.TestUnexpectedResult;
    try std.testing.expect(val.equals(.{ .number = 42 }));

    try env.define("x", .{ .number = 100 });
    const updated = env.get("x") orelse return error.TestUnexpectedResult;
    try std.testing.expect(updated.equals(.{ .number = 100 }));
}

test "Env: get non-existent returns null" {
    var env = Environment.init(std.testing.allocator, std.testing.io, null);
    defer env.deinit();

    try std.testing.expect(env.get("missing") == null);
}

test "Env: child sees parent variables" {
    var global = Environment.init(std.testing.allocator, std.testing.io, null);
    defer global.deinit();

    var local = Environment.init(std.testing.allocator, std.testing.io, &global);
    defer local.deinit();

    try global.define("y", .{ .number = 2 });
    const val = local.get("y") orelse return error.TestUnexpectedResult;
    try std.testing.expect(val.equals(.{ .number = 2 }));
}

test "Env: define in child shadows parent" {
    var global = Environment.init(std.testing.allocator, std.testing.io, null);
    defer global.deinit();

    var local = Environment.init(std.testing.allocator, std.testing.io, &global);
    defer local.deinit();

    try global.define("x", .{ .number = 1 });
    try local.define("x", .{ .number = 10 });

    const local_val = local.get("x") orelse return error.TestUnexpectedResult;
    try std.testing.expect(local_val.equals(.{ .number = 10 }));

    const global_val = global.get("x") orelse return error.TestUnexpectedResult;
    try std.testing.expect(global_val.equals(.{ .number = 1 }));
}

test "Env: assign in child modifies parent" {
    var global = Environment.init(std.testing.allocator, std.testing.io, null);
    defer global.deinit();

    var local = Environment.init(std.testing.allocator, std.testing.io, null);
    defer local.deinit();

    try global.define("x", .{ .number = 1 });

    try std.testing.expect(local.assign("x", .{ .number = 99 }));

    const global_val = global.get("x") orelse return error.TestUnexpectedResult;
    try std.testing.expect(global_val.equals(.{ .number = 99 }));
}

test "Env: assign non-existent returns false" {
    var global = Environment.init(std.testing.allocator, std.testing.io, null);
    defer global.deinit();

    var local = Environment.init(std.testing.allocator, std.testing.io, &global);
    defer local.deinit();

    try std.testing.expect(!local.assign("unknown", .{ .number = 123 }));
}
