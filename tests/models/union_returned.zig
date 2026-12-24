//! Unions passed to and returned from functions, also through an error.
const T = union(enum) { idle, run: u2, done: bool };
pub var t: T = .idle;
fn next(x: T) T {
    switch (x) {
        .idle => return .{ .run = 0 },
        .run => |n| {
            if (n == 3) return .{ .done = true };
            return .{ .run = n + 1 };
        },
        .done => return T.idle,
    }
}
fn adv(k: u2) !T {
    if (k > 1) return error.No;
    t = next(t);
    return t;
}
pub fn a(k: u2) !void {
    const r = try adv(k);
    if (r == .done and !r.done) unreachable;
}
pub fn b() !T {
    return adv(0);
}
pub fn low() bool {
    return t != .run or t.run <= 3;
}
pub fn two() bool {
    const n: u8 = switch (t) {
        .run => |x| x,
        .done => |d| @intFromBool(d),
        .idle => 0,
    };
    return n < 4;
}
