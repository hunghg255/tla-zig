//! Starts from every value of `start` and every `init` argument.
pub var start: u2 = undefined;
pub var level: u8 = 0;
pub var mode: bool = undefined;

pub fn init(boost: bool) void {
    level = start;
    if (boost) level += 1;
}

pub fn drain() void {
    if (level == 0) return;
    level -= 1;
    if (mode) level = level / 2;
}

pub fn bounded() bool {
    return level <= 4;
}
