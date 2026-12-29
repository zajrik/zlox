const zlox = @import("../.lib.zig");
const Compiler = zlox.compiler.Compiler;

/// A pointer to a compiler function that compiles an expression from source tokens.
pub const ExprFn = *const fn (*Compiler, bool) void;
