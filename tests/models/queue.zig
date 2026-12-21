//! A bounded ring buffer.
const Cap = 3;
pub var buf: [Cap]u2 = @splat(0);
pub var head: u2 = 0;
pub var len: u2 = 0;

pub fn put(v: u2) error{Full}!void {
    if (len == Cap) return error.Full;
    var tail: u8 = head;
    tail += len;
    buf[tail % Cap] = v;
    len += 1;
}

pub fn take() ?u2 {
    if (len == 0) return null;
    const v = buf[head];
    head = @intCast((@as(u8, head) + 1) % Cap);
    len -= 1;
    return v;
}

pub fn get() void {
    _ = take();
}

pub fn lenOk() bool {
    return len <= Cap;
}
