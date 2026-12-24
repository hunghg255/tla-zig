//! Recursion that never ends overflows the stack: a segmentation fault, not
//! a panic.
pub var n: u8 = 0;

fn down(x: u64) u64 {
    var pad: [4096]u8 = undefined;
    pad[x % 4096] = 1;
    if (x == 0) return 0;
    return down(if (n == 1) x + 1 else x - 1) + pad[x % 4096];
}

pub fn go() void {
    n += @intCast(down(1));
}

pub fn small() bool {
    return n < 9;
}
