//! Moving money between two accounts, where the credit can fail.
//!
//! `transfer` debits first, then credits. When the credit fails the error
//! goes back to the caller, but the debit has already happened: money
//! disappears. Uncomment the `errdefer` to put it back.
//!
//!     tla-zig examples/transfer.zig

pub var checking: u8 = 2;
pub var savings: u8 = 0;
pub var is_frozen: bool = false;

/// The bank freezes or unfreezes the savings account.
pub fn toggleFreeze() void {
    is_frozen = !is_frozen;
}

fn credit(amount: u8) error{Frozen}!void {
    if (is_frozen) return error.Frozen;
    savings += amount;
}

pub fn transfer(amount: u2) error{Frozen}!void {
    if (amount == 0 or checking < amount) return;
    checking -= amount;
    // errdefer checking += amount;
    try credit(amount);
}

/// The rule: money is neither made nor lost.
pub fn conserved() bool {
    return checking + savings == 2;
}
