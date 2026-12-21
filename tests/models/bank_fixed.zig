pub var balance: u8 = 3;

pub fn withdraw(amount: u2) error{Insufficient}!void {
    if (balance < amount) return error.Insufficient;
    balance -= amount;
}

pub fn deposit(amount: u2) void {
    if (balance + amount > 3) return;
    balance += amount;
}

pub fn never_overdrawn() bool {
    return balance <= 3;
}
