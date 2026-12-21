//! Two threads each do `counter += 1` as a read and a write: the classic
//! lost update. Each thread is a small state machine.
pub const Pc = enum { read, write, done };

pub var pc: [2]Pc = @splat(.read);
pub var tmp: [2]u8 = @splat(0);
pub var counter: u8 = 0;

pub fn step(t: u1) void {
    switch (pc[t]) {
        .read => {
            tmp[t] = counter;
            pc[t] = .write;
        },
        .write => {
            counter = tmp[t] + 1;
            pc[t] = .done;
        },
        .done => {},
    }
}

fn allDone() bool {
    for (pc) |p| {
        if (p != .done) return false;
    }
    return true;
}

pub fn no_lost_update() bool {
    return !allDone() or counter == 2;
}
