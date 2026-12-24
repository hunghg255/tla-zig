//! `try_start` returns `bool` and takes nothing, so it is read as a rule,
//! but it is really an action.
pub var n: u8 = 0;

pub fn go() void {
    if (n < 3) n += 1;
}

pub fn try_start() bool {
    if (n == 2) n = 77;
    return true;
}
