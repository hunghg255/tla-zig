---
title: Concurrency
summary: Model workers the way TLA+ does. Give each one a program counter, and make one action run one step of one worker.
---

tla-zig doesn't run threads. It explores **interleavings**: every order in which the steps of several workers can happen. To make that possible, split each worker into the steps that matter, and let the checker choose who goes next.

## A program counter per worker

Give each worker a program counter: an enum of the places it can be. Keep one per worker in an array. One action runs **one step of one worker**, chosen by its parameter:

```zig
pub const Step = enum { check, pay, take, done };

pub var tickets: u8 = 1;
pub var step: [2]Step = @splat(.check);

pub fn buyer(b: u1) void {
    switch (step[b]) {
        .check => step[b] = if (tickets > 0) .pay else .done,
        .pay => step[b] = .take,
        .take => {
            tickets -= 1;
            step[b] = .done;
        },
        .done => {},
    }
}
```

tla-zig calls `buyer(0)` and `buyer(1)` from every state, so it explores every way the two buyers can interleave. The full example is [examples/tickets.zig](repo:examples/tickets.zig).

## What counts as one step

A step is **atomic**: nothing else happens in the middle of it. Choose the steps the way the real code can be interrupted:

- each read and each write of shared memory that is not protected by a lock;
- each send and each receive of a message;
- each `await`, each yield, each call that can block.

Code between two such points can be one step. If you are not sure, split it: more steps means more interleavings, and more bugs found.

## Workers as an enum

When the workers have names, an enum reads better than an integer:

```zig
pub const Worker = enum { alice, bob };

pub var holder: ?Worker = null;
pub var in_critical: [2]bool = .{ false, false };

pub fn acquire(w: Worker) void {
    if (holder != null) return;
    holder = w;
}

pub fn enter(w: Worker) void {
    if (holder != w) return;
    in_critical[@backingInt(w)] = true;
}
```

See [examples/lock.zig](repo:examples/lock.zig), where a `release` that doesn't check who holds the lock lets both workers in.

## A network

A distributed system is a set of nodes plus a network. Model each message the network may deliver as an action, and let it be delivered in any order, more than once, or never:

```zig
/// The network delivers p's vote, perhaps late.
pub fn send_vote(p: u2, v: Vote) void { ... }

/// The network delivers p's vote again.
pub fn duplicate_vote(p: u2) void { ... }
```

That is how tla-zig found the bugs in [two-phase commit and Raft](doc:bugs-found).

## Deadlocks

A deadlock is a state from which no call changes anything: every worker waits for another. No rule is broken there, so ask for it with `--deadlock`:

```text
$ tla-zig --deadlock tests/cli/deadlock.zig
Checking deadlock.zig: 2 state variables, 1 action (2 with arguments), 1 rule, 1 initial state.
Error: Deadlock reached: no call changes this state.
Error: The behavior up to this point is:
State 1: <Initial predicate>
  lock = .{ false, false }
  pc = .{ 0, 0 }
State 2: <step(0)>
  lock = .{ true, false }
  pc = .{ 1, 0 }
State 3: <step(1)>
  lock = .{ true, true }
  pc = .{ 1, 1 }
```

It is off by default, because a model whose workers finish also ends in a state where nothing can happen. Use it for models that should run forever, or let the workers start again when they are done.

## Progress

Interleaving finds broken rules and panics. To check that something good **eventually** happens (every buyer finishes, a leader is elected) you also need fairness. See [Temporal properties](doc:temporal-properties).
