---
title: Checking real code
summary: Import the code you want to check, and write a harness whose actions are what the outside world can do to it.
---

You don't have to rewrite your code as a model. A model file can `@import` it, keep its structs as state, and call its methods from actions. The native engine runs the real code, so every `assert` in it is checked in states your tests never set up.

## The harness

The harness is a model file next to the code. It has three parts:

1. **State**: instances of your real types.
2. **Actions**: everything the outside world can do. Calls from users, messages from the network, timeouts, crashes.
3. **Rules**: what must stay true across all instances.

Here is the start of the harness that found [two bugs](doc:bugs-found#two-phase-commit) in a two-phase commit from TheAlgorithms/Zig:

```zig
const tpc = @import("two_phase_commit.zig");

pub const Choice = enum { commit, abort };

pub var coord: tpc.Coordinator = tpc.Coordinator.init(1, 3, 10);
pub var parts: [3]tpc.Participant = .{
    tpc.Participant.init(0, 1), tpc.Participant.init(1, 1), tpc.Participant.init(2, 1),
};
/// What each participant voted, once it has voted.
pub var voted: [3]?Choice = @splat(null);

pub fn start() void {
    if (coord.state != .init) return;
    coord.prepare(0);
}

/// Participant `p` votes.
pub fn vote(p: u2, choice: Choice) void {
    if (p >= 3 or coord.state != .preparing or voted[p] != null) return;
    switch (choice) {
        .commit => {
            const v = parts[p].prepare();
            coord.recordVote(p, v) catch return;
        },
        .abort => {
            parts[p].abortTransaction();
            coord.recordVote(p, .vote_abort) catch return;
        },
    }
    voted[p] = choice;
}

/// Atomic commitment: nobody commits while somebody aborts.
pub fn consistent() bool {
    var committed = false;
    var aborted = false;
    for (parts) |q| {
        if (q.committed) committed = true;
        if (q.aborted) aborted = true;
    }
    return !(committed and aborted);
}
```

The full file is [tests/realworld/tpc_duplicate_vote.zig](repo:tests/realworld/tpc_duplicate_vote.zig).

## Let the world misbehave

With a polite harness, where every message arrives exactly once and in order, that two-phase commit is correct: 161 distinct states and no error. The bugs appear as soon as the harness lets the network do what networks do:

```zig
/// The network delivers participant `p`'s vote a second time, later.
pub fn duplicateVote(p: u2) void {
    if (p >= 3) return;
    const v = voted[p] orelse return;
    coord.recordVote(p, if (v == .commit) .vote_commit else .vote_abort) catch return;
}
```

Good actions to offer:

- a message delivered **twice**;
- a message delivered **late**, after a timeout or a new term;
- a message **lost** (just never call the action);
- a **timeout** that fires whenever it may;
- a node that **crashes** and restarts from its saved state.

## What the code under test may use

The native engine checks any Zig that compiles. State can hold your structs, arrays of them, and standard library types such as `std.bit_set.IntegerBitSet`, `std.EnumSet`, `std.EnumArray` and `std.atomic.Value`. A Raft node with a 10,000-entry log works: large states are stored as their difference from the previous state.

## Keep it small

The search visits every reachable state, so the harness decides how big the model is:

- three participants or three nodes find most bugs; five are sometimes needed for quorum bugs;
- bound terms, counters and retries with a guard (`if (nodes[c].current_term >= 3) return;`);
- use `u2` and enums for parameters.

For big states, build the checker with `--release`. It is often ten times faster.

## Checking it with TLC too

The TLA+ translation only reads one file. To check real code with `--engine both`, paste it above the harness in one file. The two-phase commit and the 3-node Raft model translate that way, and TLC agrees with the native engine on each result. See [What the TLA+ translation supports](doc:tla-translation).
