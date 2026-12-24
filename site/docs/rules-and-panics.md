---
title: Rules and panics
summary: A rule is a pub fn that returns bool. A panic anywhere in your code is a bug too, and tla-zig reports whichever comes first.
---

## Rules

A rule is a `pub fn` with no parameters that returns `bool`. tla-zig checks every rule in every reachable state. When one returns `false`, it stops and shows the shortest run to that state.

```zig
/// At most one worker in the critical section.
pub fn mutual_exclusion() bool {
    return !(in_critical[0] and in_critical[1]);
}
```

```text
Error: Invariant mutual_exclusion is violated.
Error: The behavior up to this point is:
State 1: <Initial predicate>
...
```

A rule only reads state. One that changes it stops the check with status 3: it is most likely an action such as `pub fn tryStart() bool`. Without parameters it reads as a rule, so remove its `pub` and call it from an action. A rule can call helpers and use loops:

```zig
pub fn one_leader_per_term() bool {
    for (0..n) |i| for (0..n) |j| {
        if (i < j and nodes[i].state == .leader and nodes[j].state == .leader and
            nodes[i].current_term == nodes[j].current_term) return false;
    };
    return true;
}
```

In TLA+ terms a rule is an **invariant**.

## Panics are bugs

You don't need a rule for things Zig already checks. Every safety check that fires in a Debug build is reported as a bug, with the run that leads to it:

- integer overflow: `+`, `-`, `*`, `@intCast`
- index out of bounds
- `unreachable` and `std.debug.assert`
- `@panic("...")`
- `.?` on `null`
- division by zero

A segmentation fault, such as recursion that never ends, is reported the same way. So is a call that doesn't return within 10 seconds (see [`--call-timeout`](doc:cli#options)).

```text
Error: buyer(1) panicked: integer overflow
...
State 7: <buyer(1)> panics: integer overflow

Where it panicked:
tickets.zig:23:21: 0x122a51f in buyer (tickets.zig)
            tickets -= 1;
                    ^
```

This makes `assert`s in your real code worth much more. A model checker reaches states that tests never set up, and every `assert` on the way is checked.

## Errors are not panics

`return error.X` is normal control flow, not a bug. The error goes back to the caller, the state stays as the code left it, and the search goes on. If a half-done update breaks a rule, that rule fails. See [State and actions](doc:state-and-actions#errors-keep-the-state).

## Which one is reported

The search is breadth first, so tla-zig reports the broken rule or panic with the shortest run, whichever it reaches first.
