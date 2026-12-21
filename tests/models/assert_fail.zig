const std = @import("std");
pub var n: u8 = 0;

pub fn add(k: u2) void {
    if (n + k > 6) return;
    n += k;
    std.debug.assert(n != 5);
}
