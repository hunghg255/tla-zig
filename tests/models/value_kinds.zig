//! Actions that return every kind of value, with and without errors.
pub const Level = enum { low, mid, high };
pub const Pair = struct { a: u2, b: bool };

pub var level: Level = .low;
pub var items: [2]u8 = .{ 0, 0 };
pub var len: u2 = 0;

pub fn raise() Level {
    level = switch (level) {
        .low => .mid,
        .mid, .high => .high,
    };
    return level;
}

pub fn push(v: u1) error{Full}!u2 {
    if (len == 2) return error.Full;
    items[len] = v;
    len += 1;
    return len;
}

pub fn pop() ?u8 {
    if (len == 0) return null;
    len -= 1;
    const v = items[len];
    items[len] = 0;
    return v;
}

pub fn drain() !u2 {
    const n = len;
    if (n == 0) return error.Empty;
    len = 0;
    items = .{ 0, 0 };
    return n;
}

pub fn first() Pair {
    return .{ .a = len, .b = len > 0 };
}

pub fn in_bounds() bool {
    return len <= 2 and items[0] <= 1 and items[1] <= 1;
}
