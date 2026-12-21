//! Methods: `*Self` receivers, `Self = @This()`, a static `Wallet.empty()`, errdefer.
pub const Wallet = struct {
    const Self = @This();

    balance: u8 = 0,
    holds: u2 = 0,
    frozen: bool = false,

    pub fn deposit(self: *Self, amount: u8) error{Frozen}!void {
        if (self.frozen) return error.Frozen;
        self.balance += amount;
    }

    pub fn withdraw(self: *Self, amount: u8) error{ Frozen, Insufficient }!void {
        if (self.frozen) return error.Frozen;
        if (self.available() < amount) return error.Insufficient;
        self.balance -= amount;
    }

    pub fn available(self: Self) u8 {
        return self.balance -| self.holds;
    }

    pub fn hold(self: *Self) void {
        if (self.holds == 3 or self.balance <= self.holds) return;
        self.holds += 1;
    }

    pub fn release(self: *Self) void {
        if (self.holds == 0) return;
        self.holds -= 1;
    }

    pub fn empty() Self {
        return .{};
    }
};

pub var wallets: [2]Wallet = .{ Wallet.empty(), .{ .balance = 2 } };

pub fn transfer(from: u1, amount: u2) !void {
    const to = 1 - from;
    try wallets[from].withdraw(amount);
    errdefer wallets[from].deposit(amount) catch {};
    try wallets[to].deposit(amount);
}

pub fn hold(w: u1) void {
    wallets[w].hold();
}

pub fn release(w: u1) void {
    wallets[w].release();
}

pub fn freeze(w: u1) void {
    if (wallets[w].frozen) return;
    wallets[w].frozen = true;
}

pub fn conserved() bool {
    return wallets[0].balance + wallets[1].balance == 2;
}

pub fn holds_covered() bool {
    for (wallets) |w| {
        if (w.holds > w.balance) return false;
    }
    return true;
}
