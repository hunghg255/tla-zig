pub var count: u8 = 0;

pub fn increment() void {
    count += 1;
}

pub fn small() bool {
    return count < 3;
}

pub fn not_too_big() bool {
    return count <= 3;
}

pub const tla_config = .{ .constraints = .{"small"} };
