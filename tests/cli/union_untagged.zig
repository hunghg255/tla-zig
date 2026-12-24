//! An untagged union can't be state: nothing says which field is active.
pub var x: union { a: u1, b: bool } = .{ .a = 0 };
pub fn f() void {
    x = .{ .b = true };
}
