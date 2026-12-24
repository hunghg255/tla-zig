//! The same mistake in a rule that only a temporal property names.
pub var n: u8 = 0;

pub fn go() void {
    if (n < 3) n += 1;
}

pub fn done() bool {
    defer n = 0;
    return n == 3;
}

pub const tla_config = .{ .eventually = .{"done"}, .fair = .{"go"} };
