pub var x: i8 = 0;
pub var w: u3 = 0;
pub var s: u3 = 7;

pub fn bump(d: i3) void {
    if (x + d > 5 or x + d < -5) return;
    x += d;
}

pub fn spin() void {
    w +%= 3;
}

pub fn drain() void {
    s -|= 2;
}

pub fn halve() void {
    x = @divTrunc(x, 2);
}

pub fn in_range() bool {
    return x >= -5 and x <= 5 and @mod(@as(i8, w), 1) == 0;
}
