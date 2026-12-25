//! A list with a cycle: walking it never ends.
pub var next: [3]?u2 = .{ 1, 2, null };

fn length(at: ?u2) u32 {
    const n = at orelse return 0;
    return 1 + length(next[n]);
}

pub fn link(from: u1) void {
    next[2] = from;
}

pub fn is_short() bool {
    return length(0) <= 3;
}
