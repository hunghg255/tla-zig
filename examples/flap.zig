//! A message that is only sent while the server is up.
pub const Server = enum { up, down };

pub var server: Server = .up;
pub var is_sent: bool = false;

pub fn flap() void {
    server = if (server == .up) .down else .up;
}

pub fn send() void {
    if (server == .down or is_sent) return;
    is_sent = true;
}

pub fn delivers() bool {
    return is_sent;
}

pub const tla_config = .{
    .fair = .{ "flap", "send" },
    .eventually = .{"delivers"},
};
