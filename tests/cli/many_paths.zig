//! Each round of the loop in `drain` has two paths, so written out as TLA+
//! there would be 2^16. The native engine doesn't mind.
pub var items: [16]u8 = @splat(0);

pub fn set(i: u1) void {
    items[i] = 1;
}

pub fn drain() void {
    for (0..items.len) |i| {
        if (items[i] == 1) items[i] = 0;
    }
}

pub fn small() bool {
    return items[0] < 2;
}
