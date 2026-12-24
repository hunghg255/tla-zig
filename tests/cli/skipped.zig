//! Public functions that tla-zig can't call, or that look like rules but
//! aren't: it must say so.
pub var held: [2]bool = .{ false, false };

pub fn set(comptime T: type, v: T) void {
    held[0] = v;
}

pub fn count(names: []const u8) usize {
    return names.len;
}

pub fn sum(xs: [16]u8) usize {
    var n: usize = 0;
    for (xs) |x| n += x;
    return n;
}

/// Meant as a rule, but it has a parameter.
pub fn is_free(w: u1) bool {
    return !held[w];
}

/// Meant as a rule, but it can return an error.
pub fn no_one() !bool {
    return !held[0] and !held[1];
}

pub fn holder() ?u1 {
    return if (held[0]) 0 else null;
}

/// Never changes anything, because nothing ever acquires.
pub fn release(w: u1) void {
    held[w] = false;
}

pub fn mutex() bool {
    return !(held[0] and held[1]);
}
