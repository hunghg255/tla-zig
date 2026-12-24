//! A slice whose end can pass the end of the array.
pub var items: [2]u2 = .{ 1, 1 };
pub var len: usize = 0;

pub fn grow() void {
    len += 1;
}

pub fn clear() void {
    for (items[0..len]) |*x| x.* = 0;
}
