//! `.?` on an optional struct that is null, and optional structs as
//! arguments and starting values.
pub const Lease = struct { owner: u1, ttl: u2 };
pub var lease: ?Lease = undefined;

pub fn grant(l: ?Lease) void {
    if (lease == null) lease = l;
}

pub fn expire() void {
    if (lease) |l| {
        if (l.ttl == 0) lease = null;
    }
}

pub fn tick(owner: u1) void {
    if (lease == null and owner == 0) return;
    if (lease.?.owner == owner) lease.?.ttl -|= 1;
}
