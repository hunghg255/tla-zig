//! A lock with the usual API: `tryAcquire` returns whether it got the lock.
//! Bug: it says no, but takes the lock all the same.
pub var held: [2]bool = .{ false, false };

pub fn tryAcquire(w: u1) bool {
    const free = !held[1 - w];
    held[w] = true;
    return free;
}

pub fn release(w: u1) void {
    held[w] = false;
}

pub fn holder() ?u1 {
    if (held[0]) return 0;
    if (held[1]) return 1;
    return null;
}

pub fn mutual_exclusion() bool {
    return !(held[0] and held[1]);
}
