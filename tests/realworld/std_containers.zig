//! State held in Zig standard library types: tla-zig reads them as the
//! structs they are (here a packed bit set inside a struct, an array inside
//! a struct, and an atomic value).
const std = @import("std");
pub const Color = enum { red, green, blue };

pub var seen: std.EnumSet(Color) = .empty;
pub var hits: std.EnumArray(Color, u2) = .initFill(0);
pub var flag: std.atomic.Value(bool) = .init(false);

pub fn see(c: Color) void {
    seen.insert(c);
    if (hits.get(c) < 3) hits.set(c, hits.get(c) + 1);
    flag.store(true, .seq_cst);
}

pub fn forget(c: Color) void {
    seen.remove(c);
    hits.set(c, 0);
    if (seen.count() == 0) flag.store(false, .seq_cst);
}

pub fn hits_mean_seen() bool {
    for (std.enums.values(Color)) |c| {
        if ((hits.get(c) > 0) != seen.contains(c)) return false;
    }
    return flag.load(.seq_cst) == (seen.count() > 0);
}
