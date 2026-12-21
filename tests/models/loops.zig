const N = 3;
pub var slots: [N]bool = @splat(false);
pub var used: u8 = 0;

fn countUsed() u8 {
    var n: u8 = 0;
    for (slots) |s| {
        if (s) n += 1;
    }
    return n;
}

pub fn take() void {
    var i: usize = 0;
    while (i < N) : (i += 1) {
        if (!slots[i]) {
            slots[i] = true;
            used += 1;
            return;
        }
    }
}

pub fn free(i: u2) void {
    if (i >= N) return;
    if (!slots[i]) return;
    slots[i] = false;
    used -= 1;
}

pub fn consistent() bool {
    return countUsed() == used;
}
