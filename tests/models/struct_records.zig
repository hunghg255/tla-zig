//! Structs as TLA+ records: field reads and writes, arrays of structs, defaults.
pub const Owner = enum { alice, bob };
pub const Account = struct {
    balance: u8 = 2,
    locked: bool = false,
    owner: Owner,
};

pub var accts: [2]Account = .{ .{ .owner = .alice }, .{ .owner = .bob, .balance = 1 } };
pub var audit: Account = .{ .owner = .alice, .balance = 0 };

fn total() u8 {
    return accts[0].balance + accts[1].balance;
}

pub fn lock(i: u1) void {
    if (accts[i].locked) return;
    accts[i].locked = true;
}

pub fn transfer(from: u1, amount: u2) void {
    const to = 1 - from;
    if (!accts[from].locked or !accts[to].locked) return;
    if (accts[from].balance < amount) return;
    accts[from].balance -= amount;
    accts[to].balance += amount;
    audit.balance +%= 1;
}

pub fn unlock(i: u1) void {
    var a = accts[i];
    a.locked = false;
    accts[i] = a;
}

pub fn conserved() bool {
    return total() == 3;
}

pub fn owners_fixed() bool {
    return accts[0].owner == .alice and accts[1].owner == .bob;
}
