//! Each round of the loop in `drain` has two paths, so written out as TLA+
//! there would be 2^64. The native engine doesn't mind.
pub var items: [2]u8 = .{ 0, 0 };
pub var len: u2 = 0;

pub fn push(v: u1) error{Full}!void {
    if (len == 2) return error.Full;
    items[len] = v;
    len += 1;
}

pub fn pop() ?u8 {
    if (len == 0) return null;
    len -= 1;
    const v = items[len];
    items[len] = 0;
    return v;
}

pub fn drain() void {
    while (len > 0) _ = pop();
}

pub fn in_bounds() bool {
    return len <= 2;
}
