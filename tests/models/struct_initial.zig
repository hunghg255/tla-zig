//! Nested structs, optional fields, struct parameters and `= undefined`; the rule breaks in an initial state.
pub const Phase = enum { idle, busy, done };
pub const Slot = struct { phase: Phase, owner: ?u1 };
pub const Pair = struct { left: Slot, right: Slot, turns: u2 = 0 };

pub var pair: Pair = undefined;

fn fresh() Slot {
    return .{ .phase = .idle, .owner = null };
}

pub fn init(start: Phase) void {
    pair = .{ .left = fresh(), .right = .{ .phase = start, .owner = null } };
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
    pair.left = fresh();
}

pub fn busy_has_owner() bool {
    for ([_]Slot{ pair.left, pair.right }) |s| {
        if (s.phase == .busy and s.owner == null) return false;
    }
    return true;
}

/// Bug: `right` is never claimed, but `init` may start it busy with no owner.
pub fn right_ok() bool {
    return pair.right.phase != .busy or pair.right.owner != null;
}
