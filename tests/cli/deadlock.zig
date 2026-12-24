//! Two workers take two locks in opposite orders.
pub var lock: [2]bool = .{ false, false };
pub var pc: [2]u2 = .{ 0, 0 };

pub fn step(w: u1) void {
    const other = 1 - w;
    switch (pc[w]) {
        0 => {
            if (lock[w]) return;
            lock[w] = true;
            pc[w] = 1;
        },
        1 => {
            if (lock[other]) return;
            lock[other] = true;
            pc[w] = 2;
        },
        2, 3 => {
            lock = .{ false, false };
            pc[w] = 0;
        },
    }
}

pub fn exclusive() bool {
    return !(pc[0] == 2 and pc[1] == 2);
}
