---
title: Reading a failure
summary: What each part of tla-zig's output means, from the header line to the stack trace, and what the exit status says.
---

## The header

```text
Checking tickets.zig: 3 state variables, 1 action (2 with arguments), 1 rule, 1 initial state.
```

This says what tla-zig found in your file. "1 action (2 with arguments)" means one `pub fn`, called with two argument lists: `buyer(0)` and `buyer(1)`. If a number looks wrong, run `tla-zig --explain` to see the full list (see [CLI](doc:cli)).

## What went wrong

The first `Error:` line names the problem:

| Line | Meaning |
| --- | --- |
| `Error: Invariant R is violated.` | the rule `R` returned `false` |
| `Error: f(2) panicked: integer overflow` | the call `f(2)` hit a Zig safety check |
| `Error: Temporal property P (eventually) was violated.` | a run exists where `P` never happens |

## The trace

Then come the states, from the initial one to the one that broke:

```text
State 1: <Initial predicate>
  tickets = 1
  sold = 0
  step = .{ .check, .check }
State 2: <buyer(0)>
  tickets = 1
  sold = 0
  step = .{ .pay, .check }
...
State 7: <buyer(1)> panics: integer overflow
```

- `State 1: <Initial predicate>` is where the run starts.
- Each `State n: <call>` shows the call that was made, then every state variable **after** it.
- Values are printed as Zig literals. Long runs of the same value are shortened: `.{ .no_response ** 64 }` is 64 copies.
- `<f(1) returned error.Frozen>` means the call returned an error, and the state shown is what the code left behind.
- `panics: ...` on the last state means the call did not finish; there is no state after it.

The trace is the **shortest** run that breaks, because the search is breadth first.

## Where it panicked

For a panic, Zig's own stack trace follows, pointing at the line in your code:

```text
Where it panicked:
tickets.zig:23:21: 0x122a51f in buyer (tickets.zig)
            tickets -= 1;
                    ^
```

With `--release`, the trace is shorter, because ReleaseSafe inlines more.

## Loops: temporal properties

A temporal property fails with a run that goes on forever. tla-zig shows it as a lasso, a path into a loop:

- `Back to state k: <call>` means the call returns to state `k`, and the run can go round from there forever.
- `Stuttering` means the run stops: nothing happens again, and that is allowed because no fairness forces a step.

See [Temporal properties](doc:temporal-properties).

## The statistics

```text
23 states generated, 16 distinct states found, 1 states left on queue.
The depth of the complete state graph search is 6.
```

The same lines TLC prints. *Generated* counts every call that changed the state, *distinct* counts different states, and *depth* is the length of the longest shortest path. With `--engine both`, the two engines must agree on the distinct count.

## Exit status

| Status | Meaning |
| --- | --- |
| 0 | no error found |
| 1 | a rule broke, the code panicked, or a temporal property failed |
| 2 | the search did not finish (`--max-states` reached) |
| 3 | the model could not be checked, or the two engines disagree |

Use the status in scripts and CI: see [Use it in zig build test](doc:library).
