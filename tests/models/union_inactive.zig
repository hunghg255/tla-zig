//! Reading the payload of a field that isn't active panics.
pub var conn: union(enum) { closed, open: u2, closing: u2 } = .closed;

pub fn open(id: u2) void {
    if (conn == .closed) conn = .{ .open = id };
}

pub fn close() void {
    switch (conn) {
        .open => |id| conn = .{ .closing = id },
        .closed, .closing => conn = .closed,
    }
}

pub fn current() ?u2 {
    if (conn == .closed) return null;
    return conn.open;
}
