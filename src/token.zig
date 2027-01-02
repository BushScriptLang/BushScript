const std = @import("std");

//tokens types
pub const TokenType = enum {
    //keywords
    kw_let,
    kw_if,
    kw_while,
    kw_else,
    kw_fn,
    kw_for,
    kw_null,
    kw_true,
    kw_false,
    kw_return,
    kw_end,
    kw_and,
    kw_or,
    kw_break,
    kw_continue,
    //operators
    @"+",
    @"-",
    @"*",
    @"/",
    @"=",
    @".",
    @",",
    @"{",
    @"}",
    @"[",
    @"]",
    @"(",
    @")",
    @"..",
    //comparison operators
    @"!",
    @"==",
    @"!=",
    @">",
    @"<",
    @"<=",
    @">=",
    //data types
    string,
    number,
    identifier,
    //other
    eof,
    invalid,
};

//token
pub const Token = struct { lexeme: []const u8, line: usize, tag: TokenType };

//tests!
test "token_try" {
    const t = Token{ .lexeme = "+", .line = 1, .tag = TokenType.@"+" };
    try std.testing.expectEqual(TokenType.@"+", t.tag);
    try std.testing.expectEqual(@as(usize, 1), t.line);
}
