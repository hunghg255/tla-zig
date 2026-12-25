//! `@min` and `@max` have the smallest type their result fits, which
//! decides where `+|` stops.
const limit: u4 = 5;
pub var x: u4 = 0;
pub var y: i4 = 0;
pub var small: u4 = 0;
pub var same: u4 = 0;
pub var big: u4 = 0;
pub var up: i4 = 0;

pub fn set(a: u4, b: i4) void {
    const one = 1;
    const n: u4 = 1;
    x = a;
    y = b;
    small = @min(a, one) +| 1; // u1: at most 1
    same = @min(limit, a) +| 7; // u3: at most 7
    big = @max(a, n) +| 3;
    up = @max(b, 0) +| 7; // u3
}

pub fn small_is_a_bit() bool {
    return small <= 1;
}

pub fn same_fits_u3() bool {
    return same <= 7;
}

pub fn ups() bool {
    return up == 7 or (up == 0 and x == 0);
}
