---
title: Introduction
summary: tla-zig is formal verification for Zig. It checks every order of calls to your code, with every value, and shows the shortest run that breaks.
---

A unit test checks one situation: the order of calls you wrote down, with the values you picked. Bugs in stateful code usually live somewhere else. They show up when two calls happen in an order nobody thought of, when a message arrives late, or when an error leaves half of an update behind.

tla-zig checks all of those situations. You describe your system as a small Zig file: some state, the actions that change it, and the rules that must always hold. tla-zig then explores every state your actions can reach, calling each action with every value its parameters can take. If a rule can break, or your code can panic, it reports the shortest list of calls that makes it happen.

```zig
pub var balance: u8 = 3;

pub fn withdraw(amount: u2) void {
    if (amount == 0) return;
    if (balance < 1) return; // bug: should be `balance < amount`
    balance -= amount;
}

pub fn never_overdrawn() bool {
    return balance <= 3;
}
```

```text
$ tla-zig examples/bank.zig
Error: withdraw(3) panicked: integer overflow
Error: The behavior up to this point is:
State 1: <Initial predicate>
  balance = 3
State 2: <withdraw(1)>
  balance = 2
State 3: <withdraw(3)> panics: integer overflow
```

## What makes it different from tests

- **Every order.** A test calls `withdraw(1)` then `withdraw(3)` only if you wrote that. tla-zig tries every sequence, breadth first, so the trace it shows is the shortest one.
- **Every value.** Parameters are typed, and Zig's arbitrary-width integers make the type a domain: `amount: u2` means 0, 1, 2 and 3. See [The values tla-zig tries](doc:values).
- **Your real code.** The default engine runs your Zig as it is. Overflow, out-of-bounds, `unreachable` and `.?` on null are found by Zig's own safety checks, not by a reimplementation of them.
- **A second opinion.** The same file can be translated to TLA+ and checked by TLC, the model checker that ships with TLA+. With `--engine both` the two must agree. See [Engines](doc:engines).

## Where it comes from

tla-zig follows [TLA-ts](https://github.com/aidenybai/tla-ts) (TypeScript) and [tla-py](https://github.com/theexperiencecompany/tla-py) (Python). The idea comes from [TLA+](https://lamport.azurewebsites.net/tla/tla.html): a system is a set of states and the actions that move between them, and a model checker visits every reachable state. tla-zig lets you write that model in the language you already use.

## Where to go next

- Try it without installing anything in the [playground](../../playground/).
- [Install tla-zig](doc:installation), then [write your first model](doc:quickstart).
- See [the bugs it found in real code](doc:bugs-found): two-phase commit and Raft from TheAlgorithms/Zig.
- Using a coding agent? Point it at [llms.txt](../../llms.txt).
