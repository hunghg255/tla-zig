//! Patterns from real code (TheAlgorithms/Zig's two-phase commit and Raft)
//! that the translation had to learn: an `assert` alias, type aliases, a
//! function inside an enum, a field left `undefined` and then filled, a
//! local pointer, an `or` guarding an index, a 64-step loop.
const std = @import("std");
const assert = std.debug.assert;

pub const Id = u32;
pub const Capacity: u32 = 64;

pub const Phase = enum(u8) {
    idle,
    busy,
    pub fn validate(self: Phase) void {
        assert(@backingInt(self) <= 1);
    }
};

pub const Table = struct {
    owner: Id,
    phase: Phase,
    slots: [Capacity]u1,
    used: u8,

    pub fn init(owner: Id) Table {
        var t = Table{ .owner = owner, .phase = .idle, .slots = undefined, .used = 0 };
        var i: u32 = 0;
        while (i < Capacity) : (i += 1) t.slots[i] = 0;
        return t;
    }

    pub fn take(self: *Table, i: u6) void {
        self.phase.validate();
        assert(self.slots[i] == 0);
        self.slots[i] = 1;
        self.used += 1;
        self.phase = .busy;
    }
};

pub var tables: [2]Table = .{ Table.init(1), Table.init(2) };

pub fn take(t: u2, i: u2) void {
    if (t >= 2 or tables[t].slots[i] == 1) return;
    const table = &tables[t];
    table.take(i);
}

/// Bug: a table may fill three slots, and `full` says at most two.
pub fn full() bool {
    return tables[0].used <= 2 and tables[1].used <= 2;
}
