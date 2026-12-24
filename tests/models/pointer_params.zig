//! Functions that take `*T`, `*const T`, `[]T` and `[]const T`, slices and
//! pointers kept in locals, and methods that read their receiver by name.
const Account = struct {
    balance: u3 = 2,
    frozen: bool = false,

    fn give(self: *Account, to: *Account, amount: u3) error{ Frozen, Poor }!void {
        if (self.frozen or to.frozen) return error.Frozen;
        if (self.balance < amount) return error.Poor;
        self.balance -= amount;
        to.balance += amount;
    }

    /// Reads the variable it also reaches through `self`.
    fn freeze(self: *Account) void {
        self.frozen = true;
        if (accounts[0].frozen and accounts[1].frozen) self.frozen = false;
    }
};

pub var accounts: [2]Account = @splat(.{});
pub var log: [3]u2 = @splat(0);
pub var len: usize = 0;

fn sum(xs: []const Account) u4 {
    var total: u4 = 0;
    for (xs) |x| total += x.balance;
    return total;
}

fn append(items: []u2, used: *usize, value: u2) bool {
    if (used.* == items.len) return false;
    items[used.*] = value;
    used.* += 1;
    return true;
}

fn contains(items: []const u2, value: u2) bool {
    var i: usize = 0;
    while (i < items.len) : (i += 1) {
        if (items[i] == value) return true;
    }
    return false;
}

fn swap(a: *u2, b: *u2) void {
    const old = a.*;
    a.* = b.*;
    b.* = old;
}

fn reverse(xs: []u2) void {
    if (xs.len < 2) return;
    const last = xs.len - 1;
    for (0..xs.len / 2) |i| swap(&xs[i], &xs[last - i]);
}

fn richest(a: *const Account, b: *const Account) u1 {
    return if (a.balance >= b.balance) 0 else 1;
}

pub fn pay(from: u1) !void {
    try accounts[from].give(&accounts[1 - from], 1);
    const used = log[0..len];
    if (!contains(used, 1)) _ = append(&log, &len, 1);
}

pub fn freeze(who: u1) void {
    accounts[who].freeze();
}

pub fn note() void {
    const who = richest(&accounts[0], &accounts[1]);
    var copy = log;
    var n = len;
    if (append(&copy, &n, @as(u2, who) + 2)) {
        reverse(copy[0..n]);
        log = copy;
        len = n;
    }
}

pub fn clear() void {
    const rest = log[1..];
    for (rest) |*x| x.* = 0;
    log[0] = 0;
    len = 0;
}

pub fn money_is_kept() bool {
    return sum(&accounts) == 4 and sum(accounts[0..1]) <= 4;
}

pub fn never_both_frozen() bool {
    return !(accounts[0].frozen and accounts[1].frozen);
}

pub fn unused_is_zero() bool {
    for (log[len..]) |x| {
        if (x != 0) return false;
    }
    return !contains(&.{ 0, 1 }, 2);
}
