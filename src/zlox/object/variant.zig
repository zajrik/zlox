const std = @import("std");
const zlox = @import("../.lib.zig");

const Obj = zlox.object.Obj;

const comptimePrint = std.fmt.comptimePrint;

/// `Obj` variant payload type for the given object `type`.
pub fn Variant(comptime T: Obj.Type) type {
    const obj_type: type = switch (T) {
        .string => Obj.String,
        .function => Obj.Function,
        .closure => Obj.Closure,
        .native => Obj.Native,
        .upvalue => Obj.Upvalue,
        .class => Obj.Class,
        .instance => Obj.Instance,
        .method => Obj.Method,
    };

    // Enforce obj fields
    if (!@hasField(obj_type, "obj")) @compileError(comptimePrint(
        "Obj variant struct '{}' missing 'obj: Obj' header field.",
        .{obj_type},
    ));

    // Enforce obj functions
    if (!@hasDecl(obj_type, "destroy")) @compileError(comptimePrint(
        "Obj variant struct '{}' missing 'destroy' function declaration.",
        .{obj_type},
    ));
    if (!@hasDecl(obj_type, "toObj")) @compileError(comptimePrint(
        "Obj variant struct '{}' missing 'toObj' function declaration.",
        .{obj_type},
    ));
    if (!@hasDecl(obj_type, "toValue")) @compileError(comptimePrint(
        "Obj variant struct '{}' missing 'toValue' function declaration.",
        .{obj_type},
    ));
    if (!@hasDecl(obj_type, "format")) @compileError(comptimePrint(
        "Obj variant struct '{}' missing 'format' function declaration.",
        .{obj_type},
    ));

    return obj_type;
}
