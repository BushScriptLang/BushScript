const std = @import("std");

pub const RuntimeError = error{
    TypeMismatch,
    DivisionByZero,
    UndefinedVariable,
    OutOfMemory,
    WrongArgCount,
    StackOverflow,
    InvalidKey,
    OutOfRange,
    IoError,
};

pub const Diagnostic = struct {
    line: usize = 0,
    buf: [160]u8 = undefined,
    len: usize = 0,

    pub fn set(self: *Diagnostic, line: usize, comptime fmt: []const u8, args: anytype) void {
        self.line = line;
        const written = std.fmt.bufPrint(&self.buf, fmt, args) catch {
            self.len = self.buf.len;
            return;
        };
        self.len = written.len;
    }

    pub fn clear(self: *Diagnostic) void {
        self.line = 0;
        self.len = 0;
    }

    pub fn message(self: *const Diagnostic) []const u8 {
        return self.buf[0..self.len];
    }
};

pub var diagnostic: Diagnostic = .{};
