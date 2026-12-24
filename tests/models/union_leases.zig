//! Tagged unions: literals, `==`, captures by value and by pointer, a
//! payload struct written in place, methods, and an array of unions.
const std = @import("std");

pub const Slot = union(enum) {
    const Self = @This();

    free,
    leased: struct { owner: u1, left: u2 = 2 },
    broken: enum { disk, net },

    pub fn isFree(self: Self) bool {
        return self == .free;
    }

    pub fn left(self: Slot) u2 {
        return switch (self) {
            .leased => |l| l.left,
            .free, .broken => 0,
        };
    }

    pub fn tick(self: *Self) void {
        switch (self.*) {
            .leased => |*l| {
                if (l.left == 0) {
                    self.* = .free;
                } else l.left -= 1;
            },
            else => {},
        }
    }
};

pub var slots: [2]Slot = .{ .free, .{ .leased = .{ .owner = 1 } } };
pub var last: std.meta.Tag(Slot) = .free;

pub fn lease(i: u1, owner: u1) error{Taken}!void {
    if (!slots[i].isFree()) return error.Taken;
    slots[i] = .{ .leased = .{ .owner = owner } };
    last = slots[i];
}

pub fn tick(i: u1) void {
    slots[i].tick();
}

pub fn renew(i: u1) void {
    if (slots[i] == .leased and slots[i].leased.left > 0) {
        slots[i].leased.left = 2;
        last = std.meta.activeTag(slots[i]);
    }
}

pub fn fail(i: u1) void {
    if (slots[i] != .broken) slots[i] = Slot{ .broken = .net };
}

pub fn repair(i: u1) void {
    slots[i] = switch (slots[i]) {
        .broken => |why| if (why == .net) Slot{ .broken = .disk } else Slot.free,
        else => |s| s,
    };
}

pub fn lease_is_short() bool {
    for (slots) |s| if (s.left() > 2) return false;
    return true;
}
