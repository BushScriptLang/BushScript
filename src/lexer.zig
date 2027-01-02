const std = @import("std");
const token = @import("token.zig");

//lexer
pub const Lexer = struct {
    source: []const u8,
    start: usize,
    current: usize,
    line: usize,

    //lexer initialization function
    pub fn init(source: []const u8) Lexer {
        return Lexer{ .source = source, .start = 0, .current = 0, .line = 1 };
    }

    fn isAtEnd(self: *Lexer) bool {
        if (self.current == self.source.len) {
            return true;
        } else {
            return false;
        }
    }

    fn peek(self: *Lexer) u8 {
        if (self.isAtEnd()) {
            return 0;
        }
        return self.source[self.current];
    }

    fn peekNext(self: *Lexer) u8 {
        if (self.current + 1 < self.source.len) {
            return self.source[self.current + 1];
        }
        return 0;
    }

    fn advance(self: *Lexer) u8 {
        const c = self.source[self.current];
        self.current = self.current + 1;
        return c;
    }

    fn makeToken(self: *Lexer, tag: token.TokenType) token.Token {
        return token.Token{ .lexeme = self.source[self.start..self.current], .line = self.line, .tag = tag };
    }

    fn match(self: *Lexer, expected: u8) bool {
        if (isAtEnd(self)) {
            return false;
        }

        const c = self.source[self.current];

        if (c != expected) {
            return false;
        }

        self.current += 1;
        return true;
    }

    fn skipWhitespace(self: *Lexer) void {
        while (true) {
            const c = self.peek();

            switch (c) {
                ' ', '\t', '\r' => {
                    _ = self.advance();
                },
                '\n' => {
                    self.line += 1;
                    _ = self.advance();
                },
                '/' => {
                    if (self.peekNext() == '/') {
                        while (self.peek() != '\n' and !self.isAtEnd()) {
                            _ = self.advance();
                        }
                    } else {
                        return;
                    }
                },
                else => return,
            }
        }
    }

    //function for searching data types
    fn number(self: *Lexer) token.Token {
        while (std.ascii.isDigit(self.peek())) {
            _ = self.advance();
        }

        if (self.peek() == '.' and std.ascii.isDigit(self.peekNext())) {
            _ = self.advance();
            while (std.ascii.isDigit(self.peek())) {
                _ = self.advance();
            }
        }

        return self.makeToken(.number);
    }

    fn string(self: *Lexer) token.Token {
        while (self.peek() != '"' and !self.isAtEnd()) {
            if (self.peek() == '\n') {
                self.line += 1;
            }
            _ = self.advance();
        }

        if (self.isAtEnd()) {
            return self.makeToken(.invalid);
        }

        _ = self.advance();
        return self.makeToken(.string);
    }

    fn identifier(self: *Lexer) token.Token {
        while (std.ascii.isAlphanumeric(self.peek()) or self.peek() == '_') {
            _ = self.advance();
        }
        return self.makeToken(self.identifierType());
    }

    fn identifierType(self: *Lexer) token.TokenType {
        const text = self.source[self.start..self.current];

        if (std.mem.eql(u8, text, "let")) return .kw_let;
        if (std.mem.eql(u8, text, "if")) return .kw_if;
        if (std.mem.eql(u8, text, "else")) return .kw_else;
        if (std.mem.eql(u8, text, "while")) return .kw_while;
        if (std.mem.eql(u8, text, "fn")) return .kw_fn;
        if (std.mem.eql(u8, text, "for")) return .kw_for;
        if (std.mem.eql(u8, text, "null")) return .kw_null;
        if (std.mem.eql(u8, text, "true")) return .kw_true;
        if (std.mem.eql(u8, text, "false")) return .kw_false;
        if (std.mem.eql(u8, text, "return")) return .kw_return;
        if (std.mem.eql(u8, text, "end")) return .kw_end;
        if (std.mem.eql(u8, text, "and")) return .kw_and;
        if (std.mem.eql(u8, text, "or")) return .kw_or;
        if (std.mem.eql(u8, text, "break")) return .kw_break;
        if (std.mem.eql(u8, text, "continue")) return .kw_continue;

        return .identifier;
    }

    fn isIdentifierStart(c: u8) bool {
        if (std.ascii.isAlphabetic(c) or c == '_') {
            return true;
        }
        return false;
    }

    pub fn nextToken(self: *Lexer) token.Token {
        skipWhitespace(self);

        self.start = self.current;
        if (self.isAtEnd()) {
            return self.makeToken(.eof);
        }

        const c = self.advance();

        return switch (c) {
            '"' => self.string(),
            '+' => self.makeToken(.@"+"),
            '-' => self.makeToken(.@"-"),
            '*' => self.makeToken(.@"*"),
            '/' => self.makeToken(.@"/"),
            '.' => self.makeToken(if (self.match('.')) .@".." else .@"."),
            ',' => self.makeToken(.@","),
            '=' => self.makeToken(if (self.match('=')) .@"==" else .@"="),
            '!' => self.makeToken(if (self.match('=')) .@"!=" else .@"!"),
            '>' => self.makeToken(if (self.match('=')) .@">=" else .@">"),
            '<' => self.makeToken(if (self.match('=')) .@"<=" else .@"<"),
            '{' => self.makeToken(.@"{"),
            '}' => self.makeToken(.@"}"),
            '(' => self.makeToken(.@"("),
            ')' => self.makeToken(.@")"),
            '[' => self.makeToken(.@"["),
            ']' => self.makeToken(.@"]"),
            //if it identifier
            else => if (std.ascii.isDigit(c)) self.number() else if (isIdentifierStart(c)) self.identifier() else self.makeToken(.invalid),
        };
    }
};

//operators tests
fn expectTags(source: []const u8, expected: []const token.TokenType) !void {
    var lexer = Lexer.init(source);
    for (expected) |tag| {
        try std.testing.expectEqual(tag, lexer.nextToken().tag);
    }
}

//tests!
test "comparison operators" {
    try expectTags("== != <= >=", &.{ .@"==", .@"!=", .@"<=", .@">=", .eof });
}

test "numbers" {
    try expectTags("42 3.14", &.{ .number, .number, .eof });
}

test "number lexeme with fraction" {
    var lexer = Lexer.init("3.14");
    try std.testing.expectEqualStrings("3.14", lexer.nextToken().lexeme);
}

test "dot after number is not part of it" {
    try expectTags("5.", &.{ .number, .@".", .eof });
}

test "strings" {
    try expectTags("\"hello\" \"\"", &.{ .string, .string, .eof });
}

test "unterminated string" {
    try expectTags("\"abc", &.{ .invalid, .eof });
}

test "newline inside string" {
    var lexer = Lexer.init("\"a\n\" +");
    try std.testing.expectEqual(token.TokenType.string, lexer.nextToken().tag);
    const t = lexer.nextToken();
    try std.testing.expectEqual(token.TokenType.@"+", t.tag);
    try std.testing.expectEqual(@as(usize, 2), t.line);
}

test "break and continue tokens" {
    try expectTags("break continue", &.{ .kw_break, .kw_continue, .eof });
    try expectTags("breaking continued", &.{ .identifier, .identifier, .eof });
}
