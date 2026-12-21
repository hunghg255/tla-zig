//! A lock with an optional holder.
pub const User = enum { alice, bob };

pub var holder: ?User = null;
pub var uses: u8 = 0;

pub fn acquire(u: User) void {
    if (holder != null) return;
    holder = u;
}

pub fn release(u: User) void {
    if (holder) |h| {
        if (h != u) return;
        holder = null;
        uses = @min(uses + 1, 3);
    }
}

pub fn holderValid() bool {
    const h = holder orelse return true;
    return h == .alice or h == .bob;
}

pub fn small_uses() bool {
    return uses <= 3;
}
