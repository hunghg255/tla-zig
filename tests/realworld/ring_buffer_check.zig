//! Checks TheAlgorithms/Zig's tiger_style/ring_buffer.zig (vendored,
//! unmodified, in ring_buffer.zig) against a plain queue: every result must
//! match, and none of the buffer's own asserts may fail.
const std = @import("std");
const assert = std.debug.assert;
const Ring = @import("ring_buffer.zig").RingBuffer(u2, 3);

pub var ring: Ring = Ring.init();
/// The queue the ring buffer must behave like.
pub var items: [3]u2 = @splat(0);
pub var len: u2 = 0;

pub fn push(x: u2) void {
    if (ring.push(x)) |_| {
        assert(len < 3);
        items[len] = x;
        len += 1;
    } else |_| assert(len == 3);
}

pub fn pop() void {
    if (ring.pop()) |x| {
        assert(len > 0 and x == items[0]);
        for (0..2) |i| items[i] = items[i + 1];
        len -= 1;
    } else |_| assert(len == 0);
}

pub fn clear() void {
    ring.clear();
    len = 0;
}

pub fn same_len() bool {
    return ring.len() == len;
}

pub fn same_items() bool {
    var it = ring.iterator();
    var i: usize = 0;
    while (it.next()) |x| : (i += 1) {
        if (x != items[i]) return false;
    }
    return i == len;
}

pub fn back_is_last() bool {
    const back = ring.peekBack() catch return len == 0;
    return len > 0 and back == items[len - 1];
}
