/// Extra metadata associated with lox `Obj` structs.
pub const Meta = packed struct {
    /// Whether the associated object is a constant object value. Constant objects
    /// are compiled and owned by the chunk they are compiled into. They should not
    /// be freed by the garbage collector.
    is_constant: bool = false,

    /// Whether the associated object is alive as marked by the GC in a given GC cycle.
    gc_marked: bool = false,

    /// Mark the associated object as alive for the current GC cycle.
    pub fn gcMark(self: *Meta) void {
        self.gc_marked = true;
    }

    /// Unmark the associated object in preparation for the next GC cycle.
    pub fn gcUnmark(self: *Meta) void {
        self.gc_marked = false;
    }
};
