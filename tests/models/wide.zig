//! Wide integer types: their checks must stay inside TLC's 32-bit range.
pub var total: u64 = 0;
pub var delta: i32 = 0;

pub fn add(n: u8) void {
    if (total > 6) return;
    total += n;
}

pub fn shift(d: i32) void {
    if (delta + d > 4 or delta + d < -4) return;
    delta += d;
}

pub fn ok() bool {
    return total < 100 and delta >= -4;
}
