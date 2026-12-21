//! Enum fields with explicit values: @intFromEnum gives those values.
pub const Code = enum(u16) { ok = 200, moved = 301, missing = 404 };
pub var last: Code = .ok;
pub var sum: u16 = 0;
pub fn reply(c: Code) void {
    last = c;
    if (sum < 1000) sum += @backingInt(c);
}
pub fn small() bool {
    return sum < 900;
}
