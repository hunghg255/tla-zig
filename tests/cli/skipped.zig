//! `try_acquire` looks like a normal API, but it is neither an action nor a
//! rule: tla-zig must say that nothing calls it.
pub var held: [2]bool = .{ false, false };

pub fn try_acquire(w: u1) bool {
    held[w] = true;
    return true;
}

pub fn first() ?u1 {
    return if (held[0]) 0 else null;
}

pub fn set(comptime T: type, v: T) void {
    held[0] = v;
}

/// Never changes anything, because nothing ever acquires.
pub fn release(w: u1) void {
    held[w] = false;
}

pub fn mutex() bool {
    return !(held[0] and held[1]);
}
