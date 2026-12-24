//! A slice that moves isn't translated; the native engine runs it.
pub var xs: [2]u2 = .{ 1, 2 };

pub fn rotate() void {
    var s: []u2 = &xs;
    s = s[1..];
    s[0] = xs[0];
    xs[0] = 2;
}
