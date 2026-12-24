//! `at` changes nothing, but it reads out of bounds for i = 2.
pub var items: [2]u8 = .{ 7, 8 };

pub fn at(i: u2) u8 {
    return if (i < 3) items[i] else 0;
}

pub fn swap() void {
    items = .{ items[1], items[0] };
}
