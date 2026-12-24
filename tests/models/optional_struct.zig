//! Optionals of a struct, a union and an array: `.?`, captures by value and
//! by pointer, `orelse`, methods, and functions that return them.
pub const Job = struct {
    id: u1,
    left: u2 = 2,
    note: ?struct { hot: bool } = null,

    pub fn done(self: Job) bool {
        return self.left == 0;
    }

    pub fn work(self: *Job) void {
        self.left -= 1;
    }
};

pub const Msg = union(enum) { ping, ack: u1 };

pub var queue: [2]?Job = .{ null, null };
pub var running: ?Job = null;
pub var out: ?Msg = null;
pub var pair: ?[2]bool = null;

pub fn push(i: u1, id: u1) void {
    if (queue[i] == null) queue[i] = .{ .id = id };
}

fn take(i: u1) ?Job {
    const j = queue[i] orelse return null;
    queue[i] = null;
    return j;
}

pub fn start(i: u1) void {
    if (running != null) return;
    const j = take(i);
    if (j) |job| running = job;
}

pub fn step() void {
    if (running == null or running.?.done()) return;
    running.?.work();
    if (running) |*r| {
        if (r.left == 1) r.note = .{ .hot = r.id == 1 };
        if (r.note) |*n| if (r.left == 0) {
            n.hot = false;
        };
    }
}

pub fn finish() ?u1 {
    const r = running orelse return null;
    if (!r.done()) return null;
    out = if (r.id == 0) .ping else .{ .ack = r.id };
    running = null;
    return r.id;
}

pub fn answer() void {
    const m = out orelse return;
    pair = switch (m) {
        .ping => null,
        .ack => |a| .{ a == 1, false },
    };
    out = null;
}

pub fn clear() void {
    if (pair) |*p| {
        if (p[1]) pair = null else p[1] = true;
    }
}

pub fn acks_are_for_job_one() bool {
    const id = if (out) |m| (if (m == .ack) m.ack else 1) else 1;
    return id == 1 and (if (pair) |p| p[0] else true);
}
