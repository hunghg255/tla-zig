pub var items: [2]u8 = .{ 0, 0 };
pub var idx: u8 = 0;

pub fn advance() void {
    if (idx > 2) return;
    idx += 1;
}

pub fn first_ok() bool {
    return items[idx] == 0;
}
