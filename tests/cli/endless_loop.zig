//! The second call never returns.
pub var n: u8 = 0;

pub fn go() void {
    var i: u8 = 0;
    while (i != n * 2) i +%= 4;
    n += 1;
}

pub fn small() bool {
    return n < 9;
}
