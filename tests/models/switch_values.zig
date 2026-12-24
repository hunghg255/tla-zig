//! Switch expressions: checks in `else`, `unreachable`, and captures.
pub var n: u3 = 3;
pub var mode: enum { up, down, off } = .down;

pub fn step() void {
    n = switch (mode) {
        .up => n +| 1,
        .down => switch (n) {
            0 => 0,
            else => |x| x - 1,
        },
        .off => unreachable,
    };
}

pub fn turn(up: bool) void {
    mode = if (up) .up else .down;
}

pub fn in_range() bool {
    return switch (n) {
        0...6 => true,
        else => |x| x == 7,
    };
}
