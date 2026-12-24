//! Unions left `undefined`: in a struct field, and as a starting value.
pub const S = struct { u: union(enum) { a: enum(u8) { x = 5, y = 6 }, b: [2]u8 } = undefined, k: ?u2 = null };
pub const Msg = union(enum) { ping, data: struct { to: u1, body: ?u2 } };
pub var s: S = .{};
pub var inbox: Msg = undefined;
pub fn set(b: bool) void {
    s.u = if (b) .{ .a = .y } else .{ .b = .{ 1, 2 } };
}
pub fn send(m: Msg) void {
    inbox = m;
}
pub fn bump() void {
    const p = &inbox;
    switch (p.*) {
        .data => |*d| if (d.body) |v| {
            d.body = v +% 1;
            d.to = 0;
        },
        .ping => p.* = .{ .data = .{ .to = 0, .body = null } },
    }
}
