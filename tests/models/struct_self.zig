//! A method calling a method through `self`, `self.* = ...`, a local struct copy; overflows.
pub const Counter = struct {
    n: u2 = 0,
    bumps: u2 = 0,

    fn inc(self: *Counter) void {
        self.n += 1; // overflows at 3
    }

    pub fn bump(self: *Counter) void {
        self.inc();
        self.bumps +%= 1;
    }

    pub fn reset(self: *Counter) void {
        self.* = .{ .bumps = self.bumps };
    }

    pub fn isFull(self: *const Counter) bool {
        return self.n == 3;
    }
};

pub var c: Counter = .{};
pub var spare: Counter = .{};

pub fn step() void {
    if (c.isFull() and spare.n == 0) return;
    var local = spare;
    local.bump();
    spare = local;
    c.bump();
}

pub fn clear() void {
    if (!c.isFull()) return;
    c.reset();
}
