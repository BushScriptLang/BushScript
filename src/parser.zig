const std = @import("std");

const token = @import("token.zig");
const ast = @import("ast.zig");
const lexer_mod = @import("lexer.zig");

const errors = @import("errors.zig");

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

    loop_depth: usize = 0,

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

        errors.diagnostic.set(
            self.current.line,
            "expected '{s}', found '{s}'",
            .{ @tagName(tag), self.current.lexeme },
        );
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
                return self.newNode(.{ .identifier = .{ .name = tok.lexeme, .line = tok.line } });
            },
            .string => {
                const tok = self.advance();
                const content = tok.lexeme[1 .. tok.lexeme.len - 1];
                return self.newNode(.{ .string = content });
            },
            .invalid => {
                errors.diagnostic.set(self.current.line, "invalid token", .{});
                return error.UnexpectedToken;
            },
            .eof => {
                errors.diagnostic.set(self.current.line, "unexpected end of file", .{});
                return error.UnexpectedToken;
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
            .@"{" => {
                _ = self.advance();
                return self.parseTable();
            },
            else => {
                errors.diagnostic.set(self.current.line, "unexpected '{s}'", .{self.current.lexeme});
                return error.UnexpectedToken;
            },
        };
    }

    fn parsePostfix(self: *Parser) ParseError!*ast.Expr {
        var expr = try self.parsePrimary();

        while (true) {
            if (self.match(.@"(")) {
                const line = self.previous.line;
                var args: std.ArrayList(*ast.Expr) = .empty;
                errdefer args.deinit(self.allocator);

                if (!self.check(.@")")) {
                    while (true) {
                        const arg = try self.parseExpression();
                        try args.append(self.allocator, arg);
                        if (!self.match(.@",")) break;
                    }
                }

                _ = try self.consume(.@")");
                expr = try self.newNode(.{ .call = .{
                    .callee = expr,
                    .args = try args.toOwnedSlice(self.allocator),
                    .line = line,
                } });
            } else if (self.match(.@"[")) {
                const line = self.previous.line;
                const key = try self.parseExpression();
                _ = try self.consume(.@"]");
                expr = try self.newNode(.{ .index = .{
                    .object = expr,
                    .key = key,
                    .line = line,
                } });
            } else if (self.match(.@".")) {
                const line = self.previous.line;
                const field_tok = try self.consume(.identifier);
                const key = try self.newNode(.{ .string = field_tok.lexeme });
                expr = try self.newNode(.{ .index = .{
                    .object = expr,
                    .key = key,
                    .line = line,
                } });
            } else {
                break;
            }
        }

        return expr;
    }

    fn parseTable(self: *Parser) ParseError!*ast.Expr {
        const line = self.previous.line;
        var items: std.ArrayList(ast.TableItem) = .empty;
        errdefer items.deinit(self.allocator);

        while (!self.check(.@"}") and !self.check(.eof)) {
            const expr = try self.parseExpression();
            if (self.match(.@"=")) {
                const eq_line = self.previous.line;
                switch (expr.*) {
                    .identifier => |id| {
                        const val = try self.parseExpression();
                        try items.append(self.allocator, .{ .named = .{ .key = id.name, .value = val } });
                    },
                    else => {
                        errors.diagnostic.set(eq_line, "table field name must be an identifier", .{});
                        return ParseError.UnexpectedToken;
                    },
                }
            } else {
                try items.append(self.allocator, .{ .positional = expr });
            }

            if (!self.match(.@",")) break;
        }
        _ = try self.consume(.@"}");

        return self.newNode(.{ .table = .{
            .items = try items.toOwnedSlice(self.allocator),
            .line = line,
        } });
    }

    fn parseUnary(self: *Parser) ParseError!*ast.Expr {
        if (self.match(.@"-") or self.match(.@"!")) {
            const line = self.previous.line;
            const op: ast.UnaryOp = if (self.previous.tag == .@"-") .negate else .not;
            const operand = try self.parseUnary();
            return self.newNode(.{ .unary = .{ .op = op, .operand = operand, .line = line } });
        }
        return self.parsePostfix();
    }

    fn parseFactor(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseUnary();

        while (self.match(.@"*") or self.match(.@"/")) {
            const line = self.previous.line;
            const op: ast.BinaryOp = switch (self.previous.tag) {
                .@"*" => .mul,
                .@"/" => .div,
                else => unreachable,
            };
            const right = try self.parseUnary();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = op, .right = right, .line = line } });
        }
        return left;
    }

    fn parseTerm(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseFactor();

        while (self.match(.@"+") or self.match(.@"-")) {
            const line = self.previous.line;
            const op: ast.BinaryOp = switch (self.previous.tag) {
                .@"+" => .add,
                .@"-" => .sub,
                else => unreachable,
            };
            const right = try self.parseFactor();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = op, .right = right, .line = line } });
        }
        return left;
    }

    fn parseConcat(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseTerm();

        while (self.match(.@"..")) {
            const line = self.previous.line;
            const right = try self.parseTerm();
            left = try self.newNode(.{ .binary = .{
                .left = left,
                .op = .concat,
                .right = right,
                .line = line,
            } });
        }

        return left;
    }

    fn parseComparison(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseConcat();

        while (self.match(.@"<") or self.match(.@"<=") or self.match(.@">") or self.match(.@">=")) {
            const line = self.previous.line;
            const op: ast.BinaryOp = switch (self.previous.tag) {
                .@"<" => .less,
                .@"<=" => .less_equal,
                .@">" => .greater,
                .@">=" => .greater_equal,
                else => unreachable,
            };
            const right = try self.parseConcat();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = op, .right = right, .line = line } });
        }
        return left;
    }

    fn parseEquality(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseComparison();

        while (self.match(.@"==") or self.match(.@"!=")) {
            const line = self.previous.line;
            const op: ast.BinaryOp = switch (self.previous.tag) {
                .@"==" => .equal,
                .@"!=" => .not_equal,
                else => unreachable,
            };
            const right = try self.parseComparison();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = op, .right = right, .line = line } });
        }
        return left;
    }

    fn parseAnd(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseEquality();
        while (self.match(.kw_and)) {
            const line = self.previous.line;
            const right = try self.parseEquality();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = .and_, .right = right, .line = line } });
        }
        return left;
    }

    fn parseOr(self: *Parser) ParseError!*ast.Expr {
        var left = try self.parseAnd();
        while (self.match(.kw_or)) {
            const line = self.previous.line;
            const right = try self.parseAnd();
            left = try self.newNode(.{ .binary = .{ .left = left, .op = .or_, .right = right, .line = line } });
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
        const saved_depth = self.loop_depth;
        self.loop_depth = 0;
        const body = try self.parseBlock();
        self.loop_depth = saved_depth;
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

    fn parseLoopControl(self: *Parser) ParseError!ast.Stmt {
        const tok = self.advance();
        if (self.loop_depth == 0) {
            errors.diagnostic.set(tok.line, "'{s}' outside of a loop", .{tok.lexeme});
            return error.UnexpectedToken;
        }
        if (tok.tag == .kw_break) return .break_;
        return .continue_;
    }

    //while
    fn parseWhile(self: *Parser) ParseError!ast.Stmt {
        _ = try self.consume(.kw_while);
        _ = try self.consume(.@"(");
        const condition = try self.parseExpression();
        _ = try self.consume(.@")");

        self.loop_depth += 1;
        const body = try self.parseBlock();
        self.loop_depth -= 1;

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
        if (self.check(.kw_break) or self.check(.kw_continue)) return try self.parseLoopControl();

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
            else => {
                const expr = try self.parseExpression();
                if (self.match(.@"=")) {
                    const line = self.previous.line;
                    switch (expr.*) {
                        .identifier, .index => {
                            const value = try self.parseExpression();
                            return .{ .assign = .{
                                .target = expr,
                                .value = value,
                                .line = line,
                            } };
                        },
                        else => {
                            errors.diagnostic.set(line, "invalid assignment target", .{});
                            return ParseError.UnexpectedToken;
                        },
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
    try std.testing.expectEqualStrings("abc", expr.identifier.name);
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

test "parser: if and while statements" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    // "if (true) log(1) end" produces one if_ statement with else_body == null
    {
        var parser = Parser.init(arena.allocator(), "if (true) log(1) end");
        const program = try parser.parseProgram();
        try std.testing.expectEqual(@as(usize, 1), program.len);
        try std.testing.expect(program[0] == .if_);
        try std.testing.expectEqual(@as(usize, 1), program[0].if_.then_body.len);
        try std.testing.expect(program[0].if_.else_body == null);
    }

    // "if (x) log(1) else log(2) end" produces a non-empty else_body
    {
        var parser = Parser.init(arena.allocator(), "if (x) log(1) else log(2) end");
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

test "parser: diagnostic line numbers on syntax errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    //unclosed parenthesis on line 2 sets diagnostic.line to 2
    errors.diagnostic.clear();
    var parser = Parser.init(arena.allocator(), "let x = 1\nlet y = (2");
    try std.testing.expectError(error.UnexpectedToken, parser.parseProgram());
    try std.testing.expectEqual(@as(usize, 2), errors.diagnostic.line);
}

test "parser: tables, indexing, dot access, and index assignment" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    //empty, positional, named, and mixed table with trailing comma
    {
        const t0 = try parseSource(&arena, "{}");
        try std.testing.expectEqual(@as(usize, 0), t0.table.items.len);

        const t1 = try parseSource(&arena, "{ 1, 2, 3 }");
        try std.testing.expectEqual(@as(usize, 3), t1.table.items.len);
        try std.testing.expectEqual(@as(f64, 2), t1.table.items[1].positional.number);

        const t2 = try parseSource(&arena, "{ a = 1, b = 2 }");
        try std.testing.expectEqual(@as(usize, 2), t2.table.items.len);
        try std.testing.expectEqualStrings("a", t2.table.items[0].named.key);
        try std.testing.expectEqual(@as(f64, 1), t2.table.items[0].named.value.number);

        const t3 = try parseSource(&arena, "{ 1, a = 2, 3, }");
        try std.testing.expectEqual(@as(usize, 3), t3.table.items.len);
        try std.testing.expectEqual(@as(f64, 1), t3.table.items[0].positional.number);
        try std.testing.expectEqualStrings("a", t3.table.items[1].named.key);
        try std.testing.expectEqual(@as(f64, 3), t3.table.items[2].positional.number);
    }

    //t.name desugars to index with string key "name"
    {
        const expr = try parseSource(&arena, "t.name");
        try std.testing.expectEqualStrings("t", expr.index.object.identifier.name);
        try std.testing.expectEqualStrings("name", expr.index.key.string);
    }

    //t[1 + 1] has binary key expression
    {
        const expr = try parseSource(&arena, "t[1 + 1]");
        try std.testing.expectEqualStrings("t", expr.index.object.identifier.name);
        try std.testing.expect(expr.index.key.* == .binary);
    }

    //chained access t.a.b -> .index(.index(t, "a"), "b")
    {
        const expr = try parseSource(&arena, "t.a.b");
        try std.testing.expectEqualStrings("b", expr.index.key.string);
        try std.testing.expectEqualStrings("a", expr.index.object.index.key.string);
        try std.testing.expectEqualStrings("t", expr.index.object.index.object.identifier.name);
    }

    //assignment to index/field: t.x = 5 and t[0] = 1
    {
        const p1 = try parseProgramHelper(arena.allocator(), "t.x = 5");
        try std.testing.expect(p1[0].assign.target.* == .index);
        try std.testing.expectEqualStrings("x", p1[0].assign.target.index.key.string);

        const p2 = try parseProgramHelper(arena.allocator(), "t[0] = 1");
        try std.testing.expect(p2[0].assign.target.* == .index);
        try std.testing.expectEqual(@as(f64, 0), p2[0].assign.target.index.key.number);
    }

    //syntax errors
    try std.testing.expectError(error.UnexpectedToken, parseProgramHelper(arena.allocator(), "f() = 1"));
    try std.testing.expectError(error.UnexpectedToken, parseProgramHelper(arena.allocator(), "1 = 2"));
    try std.testing.expectError(error.UnexpectedToken, parseSource(&arena, "{ 1 = 2 }"));
    try std.testing.expectError(error.UnexpectedToken, parseSource(&arena, "{ 1, 2"));
    try std.testing.expectError(error.UnexpectedToken, parseSource(&arena, "t.1"));
    try std.testing.expectError(error.UnexpectedToken, parseSource(&arena, "t["));
}

test "break and continue parsing" {
    const expectError = std.testing.expectError;
    const expect = std.testing.expect;
    const expectEqual = std.testing.expectEqual;

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    //errors outside of a loop
    try expectError(error.UnexpectedToken, parseProgramHelper(allocator, "break"));
    try expectError(error.UnexpectedToken, parseProgramHelper(allocator, "continue"));
    try expectError(error.UnexpectedToken, parseProgramHelper(allocator, "if (true) break end"));
    try expectError(error.UnexpectedToken, parseProgramHelper(allocator, "fn f() break end"));

    //function inside a loop does not inherit loop_depth
    try expectError(error.UnexpectedToken, parseProgramHelper(allocator, "while (true) fn f() break end end"));

    //valid usage inside a loop (including nested if)
    _ = try parseProgramHelper(allocator, "while (true) break end");
    _ = try parseProgramHelper(allocator, "while (true) if (x) continue end end");

    //diagnostic line number and error message check
    try expectError(error.UnexpectedToken, parseProgramHelper(allocator, "let x = 1\nbreak"));
    try expectEqual(@as(usize, 2), errors.diagnostic.line);
    try expect(std.mem.indexOf(u8, errors.diagnostic.message(), "break") != null);
}
