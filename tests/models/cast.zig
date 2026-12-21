pub var big: u16 = 0;
pub var small: u4 = 0;

pub fn grow(k: u2) void {
    if (big > 20) return;
    big += @as(u16, k) * 7;
}

pub fn narrow() void {
    small = @intCast(big);
}
