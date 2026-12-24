//! Calls that change state inside a condition: `if (pop()) |v|`,
//! `while (pop()) |v|`, `pop() orelse return`, `and`, `!`, `==`, `switch`.
const std = @import("std");
const Job = struct { id: u2, urgent: bool = false };

const Queue = struct {
    items: [2]?Job = .{ null, null },
    len: u2 = 0,

    fn push(self: *Queue, j: Job) bool {
        if (self.len == 2) return false;
        self.items[self.len] = j;
        self.len += 1;
        return true;
    }

    fn pop(self: *Queue) ?Job {
        if (self.len == 0) return null;
        self.len -= 1;
        defer self.items[self.len] = null;
        return self.items[self.len];
    }
};

pub var queue: Queue = .{};
pub var sum: u4 = 0;
pub var lost: u1 = 0;
pub var busy: bool = false;

fn tryStart() bool {
    if (busy) return false;
    busy = true;
    return true;
}

fn next() error{Empty}!u2 {
    const j = queue.pop() orelse return error.Empty;
    return j.id;
}

pub fn add(id: u2, urgent: bool) void {
    if (!queue.push(.{ .id = id, .urgent = urgent })) lost = 1;
}

pub fn drain() void {
    sum = 0;
    while (queue.pop()) |j| sum += j.id;
}

pub fn drainSome() void {
    var n: u4 = 0;
    while (queue.pop()) |j| : (n += j.id) {
        if (j.urgent) break;
    } else sum = n;
}

pub fn one() void {
    if (queue.pop()) |j| {
        sum = j.id;
    } else if (lost == 1 and tryStart()) {
        lost = 0;
    }
}

pub fn finish() !void {
    if (!busy) return error.NotStarted;
    busy = false;
    switch (try next()) {
        0 => sum = 0,
        1, 2 => |v| sum = v,
        3 => {},
    }
}

pub fn refill() void {
    if (queue.len != 0 or lost == 0) return;
    std.debug.assert(queue.push(.{ .id = 1 }));
    sum -|= queue.pop().?.id;
}

pub fn peek() void {
    if (tryStart() or queue.pop() == null) return;
    const id = (queue.pop() orelse Job{ .id = 3 }).id;
    if (sum > 6) sum = id;
}

pub fn sum_is_small() bool {
    return sum <= 6;
}

pub fn slots_match() bool {
    var n: u2 = 0;
    for (queue.items) |q| {
        if (q != null) n += 1;
    }
    return n == queue.len;
}
