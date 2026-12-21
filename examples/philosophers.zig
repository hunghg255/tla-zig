//! Five dining philosophers, each picking up the left fork, then the right.
//! A benchmark: the state space is large and has no bug the rule catches.
//!
//!     tla-zig --release examples/philosophers.zig

const N = 5;
pub const Phase = enum { thinking, hungry, has_left, eating };

pub var phase: [N]Phase = @splat(.thinking);
/// Who holds each fork.
pub var fork: [N]?u3 = @splat(null);
pub var meals: [N]u2 = @splat(0);

fn left(p: u3) u3 {
    return p;
}

fn right(p: u3) u3 {
    return @intCast((@as(u8, p) + 1) % N);
}

pub fn act(p: u3) void {
    if (p >= N) return;
    switch (phase[p]) {
        .thinking => {
            if (meals[p] == 3) return;
            phase[p] = .hungry;
        },
        .hungry => {
            if (fork[left(p)] != null) return;
            fork[left(p)] = p;
            phase[p] = .has_left;
        },
        .has_left => {
            if (fork[right(p)] != null) return;
            fork[right(p)] = p;
            phase[p] = .eating;
        },
        .eating => {
            fork[left(p)] = null;
            fork[right(p)] = null;
            meals[p] += 1;
            phase[p] = .thinking;
        },
    }
}

/// The rule: a philosopher who is eating holds both forks.
pub fn eaters_hold_forks() bool {
    for (0..N) |i| {
        if (phase[i] == .eating) {
            const p: u3 = @intCast(i);
            if (fork[left(p)] != p or fork[right(p)] != p) return false;
        }
    }
    return true;
}
