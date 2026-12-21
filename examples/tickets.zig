//! Two buyers race for the last ticket.
//!
//! Each buyer checks that a ticket is left, pays, then takes it: three
//! steps, and the other buyer can run between any two of them. A test that
//! runs one buyer after the other never sees the problem.
//!
//!     tla-zig examples/tickets.zig
//!
//! In Zig the oversell is a crash: `tickets -= 1` overflows a `u8`.

pub const Step = enum { check, pay, take, done };

pub var tickets: u8 = 1;
pub var sold: u8 = 0;
pub var step: [2]Step = @splat(.check);

/// One step of buyer `b`.
pub fn buyer(b: u1) void {
    switch (step[b]) {
        .check => step[b] = if (tickets > 0) .pay else .done,
        .pay => step[b] = .take, // say, waiting for the payment
        .take => {
            tickets -= 1;
            sold += 1;
            step[b] = .done;
        },
        .done => {},
    }
}

/// The rule: never sell more tickets than there were.
pub fn never_oversold() bool {
    return sold <= 1;
}
