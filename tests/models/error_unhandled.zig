//! `catch unreachable` on an error that can happen.
pub var n: u2 = 0;

fn up() error{Top}!u2 {
    errdefer n = 0;
    n += 1;
    if (n == 3) return error.Top;
    return n;
}

pub fn step(sure: bool) void {
    const v = if (sure) up() catch unreachable else up() catch |err| {
        if (err != error.Top) n = 1;
        return;
    };
    if (v != n) unreachable;
}
