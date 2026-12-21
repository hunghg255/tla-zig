//! Two withdrawals of up to 3 from a balance of 3.
pub var balance: u8 = 3;

pub fn withdraw(amount: u2) void {
    if (amount == 0) return;
    if (balance < 1) return; // bug: should be `balance < amount`
    balance -= amount;
}

pub fn deposit(amount: u2) void {
    if (balance + amount > 3) return;
    balance += amount;
}

pub fn never_overdrawn() bool {
    return balance <= 3;
}
