//! Encapsulates the process of converting raw lox source code into a series of
//! tokens to be parsed and compiled into lox bytecode.

const std = @import("std");
const zlox = @import("../.lib.zig");

const Token = zlox.tokenizer.Token;
const TokenType = zlox.tokenizer.TokenType;

const do = zlox.common.do;
const allocfmt = zlox.mem.allocfmt;

const eql = std.mem.eql;

// =================================================================================================

const Tokenizer = @This();

/// The source code to be tokenized.
///
/// The tokenizer does not take ownership of this string.
source: []const u8,

/// Cursor pointing to the next character to be consumed/discarded during tokenization.
///
/// - Call `self.consume()` to advance the cursor and return this character.
/// - Call `self.cursor.advance()` to advance the cursor without returning this character.
cursor: Cursor,

/// Cursor pointing to the beginning of the currently-processing token's lexeme.
///
/// This is updated whenever we begin processing a new token.
lexeme: Cursor,

/// Tracks a specific position within a source string via pointer.
const Cursor = struct {
    /// Pointer to the character at the position of this cursor.
    ptr: [*]const u8,

    /// The line this cursor is pointing to.
    line: u16 = 1,

    /// The column this cursor is pointing to.
    column: u16 = 1,

    /// Advance this cursor, incrementing its pointer and column by `1`.
    fn advance(self: *Cursor) void {
        self.ptr += 1;
        self.column += 1;
    }

    /// Move this cursor down a line, incrementing its line number by `1` and setting
    /// its column number to `1`.
    ///
    /// This does not advance the cursor pointer, call this after each `advance()`
    /// call that steps over a newline character.
    fn newLine(self: *Cursor) void {
        self.line += 1;
        self.column = 1;
    }

    /// Peek at the character this cursor is pointing to.
    ///
    /// Returns the peeked character.
    fn peek(self: *const Cursor) u8 {
        return self.ptr[0];
    }

    /// Peek at the character after the character this cursor is pointing to.
    ///
    /// Returns the peeked character.
    fn peekNext(self: *const Cursor) u8 {
        return self.ptr[1];
    }
};

/// Initialize a new `Tokenizer` on the stack with the given source code string.
pub fn init(source: []const u8) Tokenizer {
    return .{
        .source = source,
        .cursor = .{ .ptr = source.ptr },
        .lexeme = .{ .ptr = source.ptr },
    };
}

/// Reset this tokenizer to the beginning of its source input.
pub fn reset(self: *Tokenizer) void {
    self.* = init(self.source);
}

/// Consumes and returns the next `Token` from the source input, or `null` if
/// we've reached the end of the source input.
pub fn next(self: *Tokenizer) ?Token {
    return if (!self.isAtEnd()) self.consumeToken() else null;
}

/// Returns whether the tokenizer has reached the end of the source code.
pub fn isAtEnd(self: *Tokenizer) bool {
    const cursor = self.cursor.ptr;
    const end = self.source.ptr + self.source.len;
    return @intFromPtr(cursor) >= @intFromPtr(end);
}

/// Advance the tokenizer, moving past the currently-processing character to the
/// next character to be processed.
///
/// Returns the currently-processing character.
fn consume(self: *Tokenizer) u8 {
    defer self.cursor.advance();
    return self.cursor.peek();
}

/// Advance the tokenizer, discarding characters until we see any non-whitespace
/// character.
fn discardWhitespace(self: *Tokenizer) void {
    while (true) switch (self.cursor.peek()) {
        ' ', '\r', '\t' => self.cursor.advance(),

        // Increment line count and reset column on newlines
        '\n' => {
            self.cursor.advance();
            self.cursor.newLine();
        },

        // Skip comments or return on single slash
        '/' => {
            if (self.cursor.peekNext() != '/') break;

            while (self.cursor.peek() != '\n' and !self.isAtEnd()) {
                self.cursor.advance();
            }
        },

        else => break,
    };
}

/// Set token lexeme start position to the current cursor position.
fn beginToken(self: *Tokenizer) void {
    self.lexeme = self.cursor;
}

/// Create and return a `Token` with the given `token_type` using the characters
/// that have been consumed/discarded since `start` as the token lexeme.
fn createToken(self: *Tokenizer, token_type: TokenType) Token {
    const line = self.lexeme.line;
    const column = self.lexeme.column;
    const length = self.cursor.ptr - self.lexeme.ptr;
    const lexeme = self.lexeme.ptr[0..length];

    return .init(token_type, lexeme, line, column);
}

/// Create and return an error token with the given `err` string as the token lexeme.
fn errorToken(self: *Tokenizer, err: []const u8) Token {
    return .init(.@"error", err, self.lexeme.line, self.lexeme.column);
}

/// Peek at the current character being processed and return whether it matches
/// `expected`.
///
/// If the character matches, the tokenizer will advance.
fn match(self: *Tokenizer, expected: u8) bool {
    if (self.isAtEnd()) return false;
    if (self.cursor.peek() != expected) return false;

    self.cursor.advance();
    return true;
}

/// Check if the remainder of the currently-processing token lexeme after `part`
/// matches the `rest` of the token text.
///
/// Returns the given `token_type` if it matches, otherwise returns `TokenType.identifier`.
///
/// ```zig
/// // Assume the input text is "class" and we've already checked 'c' and 'l'
/// _ = checkPartial("cl", "ass", .keyword_class);
/// //               ^     ^
/// //               |     `--remainder of the keyword "class" text
/// //               |
/// //               `--partial text of the keyword that is already checked
/// ```
fn checkPartial(
    self: *Tokenizer,
    part: []const u8,
    rest: []const u8,
    token_type: TokenType,
) TokenType {
    const token_len = self.cursor.ptr - self.lexeme.ptr;
    const keyword_len = part.len + rest.len;

    if (token_len != keyword_len) return .identifier;

    // Compare `rest` to the remaining token characters
    const remaining_chars = self.lexeme.ptr[part.len..token_len];
    if (eql(u8, remaining_chars, rest)) return token_type;

    return .identifier;
}

/// Determine the `TokenType` of the currently-processing word token from its lexeme.
///
/// Returns the matched keyword token type, or `TokenType.identifier` if no keyword
/// is matched.
fn wordType(self: *Tokenizer) TokenType {
    const token_len = self.cursor.ptr - self.lexeme.ptr;

    if (token_len == 1) return .identifier;

    return switch (self.lexeme.peek()) {
        'a' => self.checkPartial("a", "nd", .keyword_and),
        'b' => self.checkPartial("b", "reak", .keyword_break),

        'c' => switch (self.lexeme.peekNext()) {
            'a' => self.checkPartial("ca", "se", .keyword_case),
            'l' => self.checkPartial("cl", "ass", .keyword_class),
            'o' => self.checkPartial("co", "ntinue", .keyword_continue),
            else => .identifier,
        },

        'd' => self.checkPartial("d", "efault", .keyword_default),
        'e' => self.checkPartial("e", "lse", .keyword_else),
        'i' => self.checkPartial("i", "f", .keyword_if),

        'f' => switch (self.lexeme.peekNext()) {
            'a' => self.checkPartial("fa", "lse", .keyword_false),
            'o' => self.checkPartial("fo", "r", .keyword_for),
            'u' => self.checkPartial("fu", "n", .keyword_fun),
            else => .identifier,
        },

        'n' => self.checkPartial("n", "il", .keyword_nil),
        'o' => self.checkPartial("o", "r", .keyword_or),
        'p' => self.checkPartial("p", "rint", .keyword_print),
        'r' => self.checkPartial("r", "eturn", .keyword_return),

        's' => switch (self.lexeme.peekNext()) {
            'u' => self.checkPartial("su", "per", .keyword_super),
            'w' => self.checkPartial("sw", "itch", .keyword_switch),
            else => .identifier,
        },

        't' => switch (self.lexeme.peekNext()) {
            'h' => self.checkPartial("th", "is", .keyword_this),
            'r' => self.checkPartial("tr", "ue", .keyword_true),
            else => .identifier,
        },

        'v' => self.checkPartial("v", "ar", .keyword_var),
        'w' => self.checkPartial("w", "hile", .keyword_while),

        else => .identifier,
    };
}

/// Consume a word (keyword or identifier) from source.
///
/// Returns the tokenized word.
fn consumeWord(self: *Tokenizer) Token {
    while (isAlphaNumeric(self.cursor.peek())) self.cursor.advance();
    return self.createToken(self.wordType());
}

/// Consumes a number literal from source.
///
/// Returns the tokenized number literal.
fn consumeNumber(self: *Tokenizer) Token {
    while (isDigitOrSeparator(self.cursor.peek())) self.cursor.advance();

    // Consume floating point digits if present
    if (self.cursor.peek() == '.' and isDigitOrSeparator(self.cursor.peekNext())) {
        self.cursor.advance();
        while (isDigitOrSeparator(self.cursor.peek())) self.cursor.advance();
    }

    return self.createToken(.number);
}

/// Consumes a string literal from source.
///
/// Returns the tokenized string literal.
///
/// Expects that the opening `"` has already been consumed.
fn consumeString(self: *Tokenizer) Token {
    while (self.cursor.peek() != '"' and !self.isAtEnd()) {
        // TODO: Remove support for line breaks in normal strings, consider adding
        // a proper, separate multi-line string syntax
        if (self.cursor.peek() == '\n') {
            self.cursor.advance();
            self.cursor.newLine();
        } else {
            self.cursor.advance();
        }
    }

    if (self.isAtEnd()) return self.errorToken("Unterminated string.");

    // Consume closing quote
    self.cursor.advance();

    return self.createToken(.string);
}

/// Consume the next token from the source text.
///
/// Returns the consumed token.
fn consumeToken(self: *Tokenizer) Token {
    self.discardWhitespace();
    self.beginToken();

    if (self.isAtEnd()) return self.createToken(.eof);

    const char = self.consume();

    if (isAlpha(char)) return self.consumeWord();
    if (isDigit(char)) return self.consumeNumber();

    return switch (char) {
        '(' => self.createToken(.paren_left),
        ')' => self.createToken(.paren_right),
        '{' => self.createToken(.brace_left),
        '}' => self.createToken(.brace_right),
        ':' => self.createToken(.colon),
        ';' => self.createToken(.semicolon),
        ',' => self.createToken(.comma),
        '.' => self.createToken(.dot),

        '*' => self.createToken(if (self.match('=')) .star_equal else .star),
        '/' => self.createToken(if (self.match('=')) .slash_equal else .slash),
        '-' => self.createToken(if (self.match('=')) .minus_equal else .minus),
        '+' => self.createToken(if (self.match('=')) .plus_equal else .plus),

        '?' => self.createToken(token: {
            if (!self.match('?')) break :token .question;
            if (self.match('=')) break :token .nilish_equal;
            break :token .nilish;
        }),

        '!' => self.createToken(if (self.match('=')) .bang_equal else .bang),
        '<' => self.createToken(if (self.match('=')) .less_equal else .less),
        '>' => self.createToken(if (self.match('=')) .greater_equal else .greater),
        '=' => switch (self.cursor.peek()) {
            '=' => do(self.cursor.advance(), self.createToken(.equal_equal)),
            '>' => do(self.cursor.advance(), self.createToken(.arrow)),
            else => self.createToken(.equal),
        },

        '"' => self.consumeString(),

        else => self.errorToken(allocfmt("Unexpected character '{c}'.", .{char})),
    };
}

/// Return whether the given `char` is a digit character.
fn isDigit(char: u8) bool {
    return switch (char) {
        '0'...'9' => true,
        else => false,
    };
}

/// Return whether the given `char` is a digit character or an underscore.
fn isDigitOrSeparator(char: u8) bool {
    return char == '_' or isDigit(char);
}

/// Return whether the given `char` is an alpha character.
fn isAlpha(char: u8) bool {
    return switch (char) {
        'a'...'z', 'A'...'Z', '_' => true,
        else => false,
    };
}

/// Return whether the given `char` is an alphanumeric character.
fn isAlphaNumeric(char: u8) bool {
    return isAlpha(char) or isDigit(char);
}
