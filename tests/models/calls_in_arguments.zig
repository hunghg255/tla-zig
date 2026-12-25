//! Calls that change state inside other calls and sums run in Zig's order,
//! each seeing what the ones before it did.
pub var next: u3 = 0;
pub var got: [3]u3 = @splat(0);
pub var sum: u4 = 0;

fn take() u3 {
    next +%= 1;
    return next;
}

fn grow(n: *u3) u3 {
    n.* +|= 1;
    return n.*;
}

fn pair(a: u3, b: u3) u4 {
    return @as(u4, a) + (b -| a);
}

pub fn nested() void {
    sum = pair(take(), take());
    got[0] = @max(grow(&got[1]), take());
}

pub fn index() void {
    got[2] = got[take() % 3] +| next;
}

pub fn reset() void {
    next = 0;
}

pub fn second_after_first() bool {
    return sum <= 7;
}
