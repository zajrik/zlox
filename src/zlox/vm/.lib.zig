//! Namespace containing all members of the `vm` directory.

pub const native = @import("native.zig");

pub const CallFrame = @import("CallFrame.zig");
pub const ExecutionResult = @import("execution_result.zig").ExecutionResult;
pub const Gc = @import("Gc.zig");
pub const Vm = @import("Vm.zig");
