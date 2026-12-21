//! A lock that two workers share, with a bug in `release`.
//!
//!     tla-zig examples/lock.zig

pub const Worker = enum { alice, bob };

pub var holder: ?Worker = null;
pub var in_critical: [2]bool = .{ false, false };

pub fn acquire(w: Worker) void {
    if (holder != null) return;
    holder = w;
}

pub fn enter(w: Worker) void {
    if (holder != w) return;
    in_critical[@backingInt(w)] = true;
}

pub fn leave(w: Worker) void {
    in_critical[@backingInt(w)] = false;
}

/// Bug: anyone can release the lock, not only its holder.
pub fn release(w: Worker) void {
    _ = w;
    holder = null;
}

/// The rule: at most one worker in the critical section.
pub fn mutual_exclusion() bool {
    return !(in_critical[0] and in_critical[1]);
}
