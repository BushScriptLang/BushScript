const std = @import("std");
const Value = @import("../value.zig").Value;
const Environment = @import("../env.zig").Environment;
const RuntimeError = @import("../errors.zig").RuntimeError;
const util = @import("util.zig");

//MATH MODULE FUNCTIONS
fn builtinSqrt(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 1);
    const n = try util.asNumber(args[0]);
    return .{ .number = std.math.sqrt(n) };
}

fn builtinFloor(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 1);
    const n = try util.asNumber(args[0]);
    return .{ .number = @floor(n) };
}

fn builtinCeil(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 1);
    const n = try util.asNumber(args[0]);
    return .{ .number = @ceil(n) };
}

fn builtinAbs(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 1);
    const n = try util.asNumber(args[0]);
    return .{ .number = @abs(n) };
}

fn builtinMin(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 2);
    const a = try util.asNumber(args[0]);
    const b = try util.asNumber(args[1]);
    return .{ .number = @min(a, b) };
}

fn builtinMax(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 2);
    const a = try util.asNumber(args[0]);
    const b = try util.asNumber(args[1]);
    return .{ .number = @max(a, b) };
}

fn builtinPow(environment: *Environment, args: []const Value) RuntimeError!Value {
    _ = environment;
    try util.expectArgs(args, 2);
    const base = try util.asNumber(args[0]);
    const exp = try util.asNumber(args[1]);
    return .{ .number = std.math.pow(f64, base, exp) };
}

pub fn register(environment: *Environment) !void {
    const math = try util.defineModule(environment, "math", &.{
        .{ .name = "sqrt", .func = &builtinSqrt },
        .{ .name = "floor", .func = &builtinFloor },
        .{ .name = "ceil", .func = &builtinCeil },
        .{ .name = "abs", .func = &builtinAbs },
        .{ .name = "min", .func = &builtinMin },
        .{ .name = "max", .func = &builtinMax },
        .{ .name = "pow", .func = &builtinPow },
    });

    try math.set(.{ .string = "pi" }, .{ .number = std.math.pi });
    try math.set(.{ .string = "huge" }, .{ .number = std.math.inf(f64) });
}
