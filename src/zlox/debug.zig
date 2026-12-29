const std = @import("std");
const builtin = @import("builtin");
const zlox = @import(".lib.zig");

const Chunk = zlox.compiler.Chunk;
const OpCode = zlox.compiler.OpCode;
const Stack = zlox.object.storage.Stack;
const Obj = zlox.object.Obj;
const Value = zlox.object.Value;

const printf = std.debug.print;

// =================================================================================================

/// Whether we've compiled in debug mode.
pub const is_debug_mode = builtin.mode == .debug;

/// Whether the vm should print instruction traces during execution.
pub const trace_execution = is_debug_mode and true;

/// Whether the vm should print the stack in between instruction traces.
pub const print_stack = is_debug_mode and true;

/// Whether the vm should dump the compiled chunk when there were errors.
pub const dump_chunk = is_debug_mode and true;

/// Whether the vm should dump raw chunk bytes before dumping the chunk contents./
pub const dump_raw = is_debug_mode and true;

/// Whether Obj memory being released should be logged.
pub const obj_free = is_debug_mode and false;

/// Whether GC cycles should be logged.
pub const print_gc = is_debug_mode and true;

/// Whether GC cycles should be forced at relevant points.
pub const stress_gc = is_debug_mode and false;

/// Print the contents (instructions, values, etc.) of the chunk at address `chunk`.
pub fn disassembleChunk(chunk: *Chunk, name: []const u8) void {
    printf("== {s} ==\n", .{name});
    var offset: usize = 0;

    if (comptime dump_raw) {
        while (offset < chunk.len()) : (offset += 1) {
            printf("{X:02} ", .{chunk.instructionAt(offset)});
            if ((offset + 1) % 8 == 0) printf(" ", .{});
            if ((offset + 1) % 16 == 0) printf("\n", .{});
        }
        printf("\n", .{});
        offset = 0;
    }

    while (offset < chunk.len()) {
        offset = disassembleInstruction(chunk, offset);
    }
}

/// Prints the instruction from the chunk at address `chunk`, at `offset` in the
/// instructions array.
///
/// Returns the offset of the next instruction.
pub fn disassembleInstruction(chunk: *Chunk, offset: usize) usize {
    if (chunk.isEmpty()) return offset;

    printf("{:04} ", .{offset});

    if (offset > 0 and chunk.lineAt(offset) == chunk.lineAt(offset - 1)) {
        printf("   | ", .{});
    } else {
        printf("{:4} ", .{chunk.lineAt(offset)});
    }

    const instruction: OpCode = @fromBackingInt(chunk.instructionAt(offset));

    return switch (instruction) {
        // Constant ops
        .constant => |T| constantInstruction(T, chunk, offset),
        .nil => |T| simpleInstruction(T, offset),
        .true => |T| simpleInstruction(T, offset),
        .false => |T| simpleInstruction(T, offset),

        // Comparison ops
        .equal => |T| simpleInstruction(T, offset),
        .greater => |T| simpleInstruction(T, offset),
        .less => |T| simpleInstruction(T, offset),

        // Arithmetic ops
        .add => |T| simpleInstruction(T, offset),
        .subtract => |T| simpleInstruction(T, offset),
        .multiply => |T| simpleInstruction(T, offset),
        .divide => |T| simpleInstruction(T, offset),
        .negate => |T| simpleInstruction(T, offset),

        // Logical ops
        .not => |T| simpleInstruction(T, offset),

        // Stack ops
        .pop => |T| simpleInstruction(T, offset),
        .pop_n => |T| byteInstruction(T, chunk, offset),
        .close => |T| simpleInstruction(T, offset),
        .copy => |T| simpleInstruction(T, offset),
        .swap => |T| simpleInstruction(T, offset),

        .print => |T| simpleInstruction(T, offset),

        // Variable define/get/set etc. ops
        .global_define => |T| constantInstruction(T, chunk, offset),
        .global_set => |T| constantInstruction(T, chunk, offset),
        .global_get => |T| constantInstruction(T, chunk, offset),

        .local_set => |T| byteInstruction(T, chunk, offset),
        .local_get => |T| byteInstruction(T, chunk, offset),

        .upvalue_set => |T| byteInstruction(T, chunk, offset),
        .upvalue_get => |T| byteInstruction(T, chunk, offset),

        .property_set => |T| constantInstruction(T, chunk, offset),
        .property_get => |T| constantInstruction(T, chunk, offset),

        .super_get => |T| constantInstruction(T, chunk, offset),

        // Control flow ops
        .jump_if_false => |T| jumpInstruction(T, 1, chunk, offset),
        .jump_if_true => |T| jumpInstruction(T, 1, chunk, offset),
        .jump_if_not_nil => |T| jumpInstruction(T, 1, chunk, offset),
        .jump => |T| jumpInstruction(T, 1, chunk, offset),
        .loop => |T| jumpInstruction(T, -1, chunk, offset),

        .call => |T| byteInstruction(T, chunk, offset),
        .invoke => |T| invokeInstruction(T, chunk, offset),
        .super_invoke => |T| invokeInstruction(T, chunk, offset),

        .closure => |T| {
            var new_offset = offset + 1;
            const constant = chunk.instructionAt(new_offset);
            const function = chunk.constantAt(constant);
            const fun_obj = function.objCast(.function);

            printf("{s:<16} {d:4} {f}\n", .{ T.toString(), constant, function });

            new_offset += 1;

            var i: u8 = 0;
            while (i < fun_obj.upvalue_count) : (i += 1) {
                defer new_offset += 2;

                const is_local = chunk.instructionAt(new_offset) == 1;
                const upvalue_offset = chunk.instructionAt(new_offset + 1);
                const upvalue_label = if (is_local) "local" else "upvalue";

                printf(
                    "{d:04}    |                       {s} {d}\n",
                    .{ new_offset, upvalue_label, upvalue_offset },
                );
            }

            return new_offset;
        },

        .class => |T| constantInstruction(T, chunk, offset),
        .inherit => |T| simpleInstruction(T, offset),
        .method => |T| constantInstruction(T, chunk, offset),

        .@"return" => |T| simpleInstruction(T, offset),

        _ => {
            printf("Unknown opcode {d}\n", .{offset});
            return offset + 1;
        },
    };
}

/// Print the given `OpCode` without operands.
///
/// Returns the offset of the next instruction.
fn simpleInstruction(comptime op: OpCode, offset: usize) usize {
    printf("{s}\n", .{op.toString()});
    return offset + 1;
}

/// Print the given `OpCode`, followed by the value of the constant operand following
/// it in the compiled instructions of the given `chunk`.
///
/// Returns the offset of the next instruction (skipping over the constant operand).
fn constantInstruction(comptime op: OpCode, chunk: *Chunk, offset: usize) usize {
    const constant_offset = chunk.instructionAt(offset + 1);
    const constant_value = chunk.constantAt(constant_offset);

    printf(
        "{s:<16} {d:4} '{f}'\n",
        .{ op.toString(), constant_offset, constant_value },
    );

    return offset + 2;
}

/// Print the given `OpCode`, followed by the raw byte operand following it in the
/// compiled instructions of the given `chunk`.
fn byteInstruction(comptime op: OpCode, chunk: *Chunk, offset: usize) usize {
    const byte = chunk.instructionAt(offset + 1);
    printf("{s:<16} {d:4}\n", .{ op.toString(), byte });
    return offset + 2;
}

/// Print the given `OpCode`, followed by the jump offset operand following it in
/// the compiled instructions of the given `chunk`.
fn jumpInstruction(comptime op: OpCode, sign: i2, chunk: *const Chunk, offset: usize) usize {
    var jump: i32 = chunk.instructionAt(offset + 1);
    jump <<= 8;
    jump |= chunk.instructionAt(offset + 2);
    jump *= sign;

    const dest = @as(i32, @intCast(offset + 3)) + jump;

    printf("{s:<16} {d:4} -> {d}\n", .{ op.toString(), offset, dest });

    return offset + 3;
}

/// Print the given `OpCode`, followed by the identifier offset operand and the arg
/// count operand following it in the given `chunk`.
fn invokeInstruction(comptime op: OpCode, chunk: *const Chunk, offset: usize) usize {
    const ident_offset = chunk.instructionAt(offset + 1);
    const arg_count = chunk.instructionAt(offset + 2);
    const ident = chunk.constantAt(ident_offset);

    printf(
        "{s:<16} ({d} args) {d:4} '{f}'\n",
        .{ op.toString(), arg_count, ident_offset, ident },
    );

    return offset + 3;
}
