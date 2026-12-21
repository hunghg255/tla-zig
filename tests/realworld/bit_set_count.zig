//! A counter kept beside a std.bit_set.IntegerBitSet drifts when `add`
//! doesn't check whether the bit is already set. The checker finds it.
const std = @import("std");
const Set = std.bit_set.IntegerBitSet(4);

pub var set: Set = .empty;
pub var count: u8 = 0;

pub fn add(i: u2) void {
    set.set(i);
    count += 1;
}

pub fn remove(i: u2) void {
    if (!set.isSet(i)) return;
    set.unset(i);
    count -= 1;
}

pub fn count_matches() bool {
    return set.count() == count;
}
