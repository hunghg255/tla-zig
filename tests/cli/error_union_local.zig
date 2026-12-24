//! An error union kept in a local isn't translated; the native engine runs it.
pub var n: u2 = 0;

fn up() error{Top}!void {
    if (n == 3) return error.Top;
    n += 1;
}

pub fn step() void {
    const r = up();
    r catch {
        n = 0;
    };
}
