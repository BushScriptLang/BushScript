const std = @import("std");
const parser_mod = @import("parser.zig");
const interpreter = @import("interpreter.zig");
const Value = @import("value.zig").Value;
const env = @import("env.zig");
const native = @import("lib/core.zig");
const errors = @import("errors.zig");

fn printDiagnostic(path: []const u8, source: []const u8, fallback_err: anyerror) void {
    const diag = &errors.diagnostic;
    if (diag.line > 0 and diag.len > 0) {
        std.debug.print("[bsc] {s}:{d}: error: {s}\n", .{ path, diag.line, diag.message() });

        var lines = std.mem.splitScalar(u8, source, '\n');
        var current_line: usize = 1;
        while (lines.next()) |line_text| {
            if (current_line == diag.line) {
                const trimmed = std.mem.trimEnd(u8, line_text, "\r");
                std.debug.print("    {s}\n", .{trimmed});
                break;
            }
            current_line += 1;
        }
    } else {
        std.debug.print("[bsc] {s}: error: {s}\n", .{ path, @errorName(fallback_err) });
    }
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();

    var args = try init.minimal.args.iterateAllocator(arena);
    //skipping zero arguments (it program name)
    _ = args.next();

    const path = args.next() orelse {
        std.debug.print("[bsc] usage: bsc file.bsс\n", .{});
        return;
    };

    if (std.mem.eql(u8, path, "-v") or std.mem.eql(u8, path, "--version")) {
        std.debug.print("BushScript 1.0.0, 2027, by arsromnov and contributors\n", .{});
        return;
    }

    if (std.mem.eql(u8, path, "-h") or std.mem.eql(u8, path, "--hrlp")) {
        std.debug.print("Usage: bsc <filename> \n Options: \n -v, --version: show version \n -h, --help: show this messange", .{});
        return;
    }

    //reading file
    const source = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(1024 * 1024)) catch |err| {
        std.debug.print("[bsc] {s}: cant read file: {s}\n", .{ path, @errorName(err) });
        std.process.exit(1);
    };

    //creating main environment
    var Environment = env.Environment.init(arena, io, null);
    defer Environment.deinit();

    //native functions init
    try native.registerAll(&Environment);

    errors.diagnostic.clear();
    var parser = parser_mod.Parser.init(arena, source);

    const program = parser.parseProgram() catch |err| {
        printDiagnostic(path, source, err);
        std.process.exit(1);
    };

    _ = interpreter.execBlock(program, &Environment) catch |err| {
        printDiagnostic(path, source, err);
        std.process.exit(1);
    };
}

test {
    _ = @import("lexer.zig");
    _ = @import("parser.zig");
    _ = @import("interpreter.zig");
    _ = @import("value.zig");
    _ = @import("env.zig");
    _ = @import("token.zig");
    _ = @import("ast.zig");
}
