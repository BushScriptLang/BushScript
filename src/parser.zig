const std = @import("std");

const token = @import("token.zig");
const ast = @import("ast.zig");
const lexer_mod = @import("lexer.zig");

//errors
pub const ParseError = error{
    OutOfMemory,
    UnexpectedToken,
    InvalidNumber,
};

pub const Parser = struct {
    lexer: lexer_mod.Lexer,
    current: token.Token,
    previous: token.Token,
    allocator: std.mem.Allocator,

    pub fn init(alloc: std.mem.Allocator, source: []const u8) Parser {
        var lex = lexer_mod.Lexer.init(source);
        const first_token = lex.nextToken();

        return .{ .lexer = lex, .current = first_token, .previous = first_token, .allocator = alloc };
    }

    fn newNode(self: *Parser, value: ast.Expr) ParseError!*ast.Expr {
        const node = try self.allocator.create(ast.Expr);
        node.* = value;
        return node;
    }

    fn advance(self: *Parser) token.Token {
        self.previous = self.current;
        if (self.current.tag != .eof) {
            self.current = self.lexer.nextToken();
        }
        return self.previous;
    }

    fn check(self: *Parser, tag: token.TokenType) bool {
        return self.current.tag == tag;
    }

    fn match(self: *Parser, tag: token.TokenType) bool {
        if (self.check(tag)) {
            _ = self.advance();
            return true;
        }
        return false;
    }

    fn consume(self: *Parser, tag: token.TokenType) ParseError!token.Token {
        if (self.check(tag)) {
            return self.advance();
        }
        return error.UnexpectedToken;
    }

    fn parsePrimary(self: *Parser) ParseError!*ast.Expr {
        return switch (self.current.tag) {
            .number => {
                const tok = self.advance();
                const value = std.fmt.parseFloat(f64, tok.lexeme) catch return error.InvalidNumber;
                return self.newNode(.{ .number = value });
            },
            .identifier => {
                const tok = self.advance();
                return self.newNode(.{ .identifier = tok.lexeme });
            },
            .string => {
                const tok = self.advance();
                const content = tok.lexeme[1 .. tok.lexeme.len - 1];
                return self.newNode(.{ .string = content });
            },
            .kw_true => {
                _ = self.advance();
                return self.newNode(.{ .boolean = true });
            },
            .kw_false => {
                _ = self.advance();
                return self.newNode(.{ .boolean = false });
            },
            .kw_null => {
                _ = self.advance();
                return self.newNode(.null);
            },
            .@"(" => {
                _ = self.advance(); // deleting '('
                const expr = try self.parseExpression();
                _ = try self.consume(.@")"); // want ')'
                return expr;
            },
            else => return error.UnexpectedToken,
        };
    }

    fn parseCall(self: *Parser) ParseError!*ast.Expr {
        var expr = try self.parsePrimary();

        while (self.match(.@"(")) {
            var args: std.ArrayList(*ast.Expr) = .empty;
            errdefer args.deinit(self.allocator);

            //arguments searching
            if (!self.check(.@")")) {
                while (true) {
                    const arg = try self.parseExpression();
                    try args.append(self.allocator, arg);
                    if (!self.match(.@",")) break;
                }
            }

            _ = try self.consume(.@")");
            const args_slice = try args.toOwnedSlice(self.allocator);
            expr = try self.newNode(.{ .call = .{
                .callee = expr,
                .args = args_slice,
            } });
        }

        return expr;
    }

    fn parseUnary(self: *Parser) ParseError!*ast.Expr {
        if (self.match(.@"-") or self.match(.@"!")) {
            const op: ast.UnaryOp = if (self.previous.tag == .@"-") .negate else .not;
            const operand = try self.parseUnary();
            return self.newNode(.{ .unary = .{ .op = op, .operand = operand } });
        }
        return self.parseCall();
    }

    fn parseFactor(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseUnary();

        while (self.match(.@"*") or self.match(.@"/")) {
            const op: ast.BinaryOp = switch (self.previous.tag) {
                .@"*" => .mul,
                .@"/" => .div,
                else => unreachable,
            };
            const right = try self.parseUnary();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = op, .right = right } });
        }
        return left;
    }

    fn parseTerm(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseFactor();

        while (self.match(.@"+") or self.match(.@"-")) {
            const op: ast.BinaryOp = switch (self.previous.tag) {
                .@"+" => .add,
                .@"-" => .sub,
                else => unreachable,
            };
            const right = try self.parseFactor();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = op, .right = right } });
        }
        return left;
    }

    fn parseComparison(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseTerm();

        while (self.match(.@"<") or self.match(.@"<=") or self.match(.@">") or self.match(.@">=")) {
            const op: ast.BinaryOp = switch (self.previous.tag) {
                .@"<" => .less,
                .@"<=" => .less_equal,
                .@">" => .greater,
                .@">=" => .greater_equal,
                else => unreachable,
            };
            const right = try self.parseTerm();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = op, .right = right } });
        }
        return left;
    }

    fn parseEquality(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseComparison();

        while (self.match(.@"==") or self.match(.@"!=")) {
            const op: ast.BinaryOp = switch (self.previous.tag) {
                .@"==" => .equal,
                .@"!=" => .not_equal,
                else => unreachable,
            };
            const right = try self.parseComparison();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = op, .right = right } });
        }
        return left;
    }

    fn parseAnd(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseEquality();
        while (self.match(.kw_and)) {
            const right = try self.parseEquality();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = .and_, .right = right } });
        }
        return left;
    }

    fn parseOr(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseAnd();
        while (self.match(.kw_or)) {
            const right = try self.parseAnd();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = .or_, .right = right } });
        }
        return left;
    }

    //program parsing
    pub fn parseProgram(self: *Parser) ParseError![]ast.Stmt {
        var list: std.ArrayList(ast.Stmt) = .empty;
        errdefer list.deinit(self.allocator);

        while (self.current.tag != .eof) {
            const stmt = try self.parseStatement();
            try list.append(self.allocator, stmt);
        }

        return list.toOwnedSlice(self.allocator);
    }

    //blocks parsing for if/while
    fn parseBlock(self: *Parser) ParseError![]ast.Stmt {
        var list: std.ArrayList(ast.Stmt) = .empty;
        errdefer list.deinit(self.allocator);

        while (!self.check(.kw_end) and !self.check(.kw_else) and !self.check(.eof)) {
            const stmt = try self.parseStatement();
            try list.append(self.allocator, stmt);
        }

        return list.toOwnedSlice(self.allocator);
    }

    fn parseFunction(self: *Parser) ParseError!ast.Stmt {
        _ = try self.consume(.kw_fn);
        const name_tok = try self.consume(.identifier);
        _ = try self.consume(.@"(");

        var params: std.ArrayList([]const u8) = .empty;
        errdefer params.deinit(self.allocator);

        if (!self.check(.@")")) {
            while (true) {
                const param_tok = try self.consume(.identifier);
                try params.append(self.allocator, param_tok.lexeme);
                if (!self.match(.@",")) break;
            }
        }

        _ = try self.consume(.@")");
        const body = try self.parseBlock();
        _ = try self.consume(.kw_end);

        return .{ .function = .{
            .name = name_tok.lexeme,
            .params = try params.toOwnedSlice(self.allocator),
            .body = body,
        } };
    }

    fn parseReturn(self: *Parser) ParseError!ast.Stmt {
        _ = try self.consume(.kw_return);

        if (self.check(.kw_end) or self.check(.kw_else) or self.check(.eof)) {
            return .{ .return_ = null };
        }

        const value = try self.parseExpression();
        return .{ .return_ = value };
    }

    //if/else
    fn parseIf(self: *Parser) ParseError!ast.Stmt {
        _ = try self.consume(.kw_if);
        _ = try self.consume(.@"(");
        const condition = try self.parseExpression();
        _ = try self.consume(.@")");

        const then_body = try self.parseBlock();

        var else_body: ?[]ast.Stmt = null;
        if (self.match(.kw_else)) {
            else_body = try self.parseBlock();
        }

        _ = try self.consume(.kw_end);

        return .{ .if_ = .{
            .condition = condition,
            .then_body = then_body,
            .else_body = else_body,
        } };
    }

    //while
    fn parseWhile(self: *Parser) ParseError!ast.Stmt {
        _ = try self.consume(.kw_while);
        _ = try self.consume(.@"(");
        const condition = try self.parseExpression();
        _ = try self.consume(.@")");

        const body = try self.parseBlock();

        _ = try self.consume(.kw_end);

        return .{ .while_ = .{
            .condition = condition,
            .body = body,
        } };
    }

    //statement parsing
    fn parseStatement(self: *Parser) ParseError!ast.Stmt {
        if (self.check(.kw_if)) return try self.parseIf();
        if (self.check(.kw_while)) return try self.parseWhile();
        if (self.check(.kw_fn)) return try self.parseFunction();
        if (self.check(.kw_return)) return try self.parseReturn();

        switch (self.current.tag) {
            .kw_let => {
                _ = self.advance();
                const name_tok = try self.consume(.identifier);
                _ = try self.consume(.@"=");
                const value = try self.parseExpression();
                return .{ .let = .{
                    .name = name_tok.lexeme,
                    .value = value,
                } };
            },
            .kw_log => {
                _ = self.advance();
                const expr = try self.parseExpression();
                return .{ .log = expr };
            },
            else => {
                const expr = try self.parseExpression();
                if (self.match(.@"=")) {
                    switch (expr.*) {
                        .identifier => |name| {
                            const value = try self.parseExpression();
                            return .{ .assign = .{
                                .name = name,
                                .value = value,
                            } };
                        },
                        else => return error.UnexpectedToken,
                    }
                }
                return .{ .expression = expr };
            },
        }
    }

    pub fn parseExpression(self: *Parser) ParseError!*ast.Expr {
        return self.parseOr();
    }
};

//tests and support functions for it
fn parseSource(arena: *std.heap.ArenaAllocator, source: []const u8) ParseError!*ast.Expr {
    var parser = Parser.init(arena.allocator(), source);
    const expr = try parser.parseExpression();
    if (!parser.check(.eof)) return error.UnexpectedToken;
    return expr;
}

fn parseProgramHelper(allocator: std.mem.Allocator, source: []const u8) ![]ast.Stmt {
    var parser = Parser.init(allocator, source);
    return parser.parseProgram();
}

test "primary: number 42" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const expr = try parseSource(&arena, "42");
    try std.testing.expectEqual(@as(f64, 42), expr.number);
}

test "primary: string without quotes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const expr = try parseSource(&arena, "\"hi\"");
    try std.testing.expectEqualStrings("hi", expr.string);
}

test "primary: true and null" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const expr_true = try parseSource(&arena, "true");
    try std.testing.expectEqual(true, expr_true.boolean);

    const expr_null = try parseSource(&arena, "null");
    try std.testing.expectEqual(std.meta.Tag(ast.Expr).null, std.meta.activeTag(expr_null.*));
}

test "primary: identifier abc" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const expr = try parseSource(&arena, "abc");
    try std.testing.expectEqualStrings("abc", expr.identifier);
}

test "unary: -5" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const expr = try parseSource(&arena, "-5");
    try std.testing.expectEqual(ast.UnaryOp.negate, expr.unary.op);
    try std.testing.expectEqual(@as(f64, 5), expr.unary.operand.number);
}

test "unary recursion: !!true" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const expr = try parseSource(&arena, "!!true");
    try std.testing.expectEqual(ast.UnaryOp.not, expr.unary.op);
    try std.testing.expectEqual(ast.UnaryOp.not, expr.unary.operand.unary.op);
    try std.testing.expectEqual(true, expr.unary.operand.unary.operand.boolean);
}

test "grouping: (7) creates no extra node" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const expr = try parseSource(&arena, "(7)");
    try std.testing.expectEqual(@as(f64, 7), expr.number);
}

test "syntax errors: unclosed and stray parens" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try std.testing.expectError(error.UnexpectedToken, parseSource(&arena, "(7"));
    try std.testing.expectError(error.UnexpectedToken, parseSource(&arena, ")"));
}

test "precedence: 1 + 2 * 3" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const expr = try parseSource(&arena, "1 + 2 * 3");
    try std.testing.expectEqual(ast.BinaryOp.add, expr.binary.op);
    try std.testing.expectEqual(@as(f64, 1), expr.binary.left.number);
    try std.testing.expectEqual(ast.BinaryOp.mul, expr.binary.right.binary.op);
}

test "parse statements: let, assign, log, multiple" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const s1 = try parseProgramHelper(alloc, "let x = 5");
    try std.testing.expectEqual(@as(usize, 1), s1.len);
    try std.testing.expectEqualStrings("x", s1[0].let.name);

    const s2 = try parseProgramHelper(alloc, "x = 1 + 2");
    try std.testing.expectEqual(@as(usize, 1), s2.len);
    try std.testing.expectEqualStrings("x", s2[0].assign.name);

    const s3 = try parseProgramHelper(alloc, "log 1");
    try std.testing.expectEqual(@as(usize, 1), s3.len);
    try std.testing.expect(s3[0] == .log);

    const s4 = try parseProgramHelper(alloc, "let a = 1 let b = 2");
    try std.testing.expectEqual(@as(usize, 2), s4.len);
    try std.testing.expectEqualStrings("a", s4[0].let.name);
    try std.testing.expectEqualStrings("b", s4[1].let.name);

    try std.testing.expectError(error.UnexpectedToken, parseProgramHelper(alloc, "1 = 2"));
}

test "parser: if and while statements" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    //"if (true) log 1 end" produces one if_ statement with else_body == null
    {
        var parser = Parser.init(arena.allocator(), "if (true) log 1 end");
        const program = try parser.parseProgram();
        try std.testing.expectEqual(@as(usize, 1), program.len);
        try std.testing.expect(program[0] == .if_);
        try std.testing.expectEqual(@as(usize, 1), program[0].if_.then_body.len);
        try std.testing.expect(program[0].if_.else_body == null);
    }

    //"if (x) log 1 else log 2 end" produces a non-empty else_body
    {
        var parser = Parser.init(arena.allocator(), "if (x) log 1 else log 2 end");
        const program = try parser.parseProgram();
        try std.testing.expectEqual(@as(usize, 1), program.len);
        try std.testing.expect(program[0] == .if_);
        try std.testing.expect(program[0].if_.else_body != null);
        try std.testing.expectEqual(@as(usize, 1), program[0].if_.else_body.?.len);
    }
}

test "parser: block syntax errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    //missing 'end'
    {
        var parser = Parser.init(arena.allocator(), "if (x) log 1");
        try std.testing.expect(std.meta.isError(parser.parseProgram()));
    }

    //missing parentheses around condition
    {
        var parser = Parser.init(arena.allocator(), "if x log 1 end");
        try std.testing.expect(std.meta.isError(parser.parseProgram()));
    }
}
