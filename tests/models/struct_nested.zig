//! Nested structs; `reset` makes a busy slot with no owner after a few steps.
pub const Phase = enum { idle, busy, done };
pub const Slot = struct { phase: Phase, owner: ?u1 };
pub const Pair = struct { left: Slot, right: Slot, turns: u2 = 0 };

pub var pair: Pair = undefined;

fn fresh() Slot {
    return .{ .phase = .idle, .owner = null };
}

pub fn init(start: Phase) void {
    pair = .{ .left = fresh(), .right = .{ .phase = if (start == .busy) .idle else start, .owner = null } };
}

pub fn claim(w: u1, s: Slot) void {
    if (s.phase != .idle) return;
    if (pair.left.owner != null) return;
    pair.left = s;
    pair.left.owner = w;
    pair.left.phase = .busy;
    pair.turns +%= 1;
}

pub fn finish() void {
    const o = pair.left.owner orelse return;
    _ = o;
    switch (pair.left.phase) {
        .busy => pair.left.phase = .done,
        else => return,
    }
}

pub fn reset() void {
    if (pair.left.phase != .done) return;
    pair.left.owner = null;
    pair.left.phase = if (pair.turns == 2) .busy else .idle;
}

pub fn busy_has_owner() bool {
    for ([_]Slot{ pair.left, pair.right }) |s| {
        if (s.phase == .busy and s.owner == null) return false;
    }
    return true;
}

pub fn right_ok() bool {
    return pair.right.phase != .busy or pair.right.owner != null;
}
