//! A transfer that debits first and fails half way. Without the
//! `errdefer`, money disappears.
pub var a: u8 = 2;
pub var b: u8 = 0;
pub var frozen: bool = false;

pub fn freeze() void {
    frozen = !frozen;
}

fn credit(amount: u8) !void {
    if (frozen) return error.Frozen;
    b += amount;
}

pub fn transfer(amount: u2) !void {
    if (amount == 0 or a < amount) return;
    a -= amount;
    errdefer a += amount;
    try credit(amount);
}

pub fn conserved() bool {
    return a + b == 2;
}
