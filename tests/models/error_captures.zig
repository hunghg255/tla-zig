//! `catch |err|`, `if (f()) |v| ... else |err|`, `switch (err)`, passing an
//! error on, and `return` of a branch that is an error.
const E = error{ Empty, Full, Busy };

pub var items: [2]u2 = .{ 0, 0 };
pub var len: usize = 0;
pub var locked: bool = false;
pub var retries: u2 = 0;
pub var last: enum { none, empty, full, busy } = .none;

fn lock() E!void {
    if (locked) return error.Busy;
    locked = true;
}

fn push(v: u2) E!void {
    try lock();
    defer locked = false;
    if (len == items.len) return error.Full;
    items[len] = v;
    len += 1;
}

fn top() E!u2 {
    return switch (len) {
        0 => error.Empty,
        else => |n| if (locked) error.Busy else items[n - 1],
    };
}

fn pop() E!u2 {
    const v = top() catch |err| return err;
    len -= 1;
    items[len] = 0;
    return v;
}

fn first() E!u2 {
    return if (len > 0) items[0] else error.Empty;
}

pub fn add(v: u2) void {
    push(v) catch |err| switch (err) {
        error.Full => last = .full,
        error.Busy, error.Empty => {
            last = .busy;
            retries +|= 1;
        },
    };
}

pub fn take() E!u2 {
    if (pop()) |v| {
        last = .none;
        return v;
    } else |err| {
        if (err == error.Busy) locked = false;
        return err;
    }
}

pub fn takeOrZero() void {
    const v = pop() catch |err| switch (err) {
        error.Empty => 0,
        error.Busy => return,
        else => unreachable,
    };
    items[0] = first() catch v;
    if (len == 0) items[0] = 0;
}

pub fn hold() void {
    if (lock()) {
        retries = 0;
    } else |_| last = .busy;
}

pub fn release() !void {
    if (!locked) return error.NotLocked;
    {
        // Runs at the end of this block, before the check below.
        defer locked = false;
        retries = 1;
    }
    if (locked) unreachable;
}

pub fn drain() void {
    for (0..3) |_| {
        const v = pop() catch |e| {
            last = if (e == error.Empty) .empty else .busy;
            break;
        };
        if (v == 3) continue;
        retries = v;
    }
}

pub fn unused_slots_are_zero() bool {
    for (items, 0..) |v, i| {
        if (i >= len and v != 0) return false;
    }
    return true;
}
