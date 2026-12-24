---
title: Temporal properties
summary: Check that something eventually happens, with fairness for actions that must keep running. Everything goes in one tla_config declaration.
---

A rule says something is true in every state. Some properties are about the future instead: a job eventually finishes, a light keeps turning green. Zig has no decorators, so one declaration names the functions:

```zig
pub const tla_config = .{
    .constraints = .{"small"},             // stop searching where small() is false
    .fair = .{"finish"},                   // weak fairness
    .strong_fair = .{"send"},              // strong fairness
    .eventually = .{"finishes"},           // <>finishes
    .always_eventually = .{"green"},       // []<>green
    .eventually_always = .{"settled"},     // <>[]settled
    .leads_to = .{.{ "running", "done" }}, // running ~> done
    .ignore = .{"debugDump"},              // a pub fn that is not an action or rule
};
```

A function named here is not also checked as a rule.

## Properties

| Field | TLA+ | Holds when |
| --- | --- | --- |
| `.eventually` | `<>P` | every run reaches a state where `P` is true |
| `.always_eventually` | `[]<>P` | `P` is true again and again, forever |
| `.eventually_always` | `<>[]P` | from some point on, `P` stays true |
| `.leads_to` | `P ~> Q` | whenever `P` is true, `Q` is true then or later |

Each named function is a `pub fn ...() bool`, like a rule.

## Why a job may never finish

```zig
pub const Status = enum { queued, running, done };
pub var status: Status = .queued;

pub fn start() void {
    if (status != .queued) return;
    status = .running;
}

pub fn finish() void {
    if (status != .running) return;
    status = .done;
}

pub fn finishes() bool {
    return status == .done;
}

pub const tla_config = .{
    .eventually = .{"finishes"},
    .fair = .{"finish"},
};
```

```text
$ tla-zig examples/job.zig
Error: Temporal property finishes (eventually) was violated.
Error: The following behavior constitutes a counter-example:
State 1: <Initial predicate>
  status = .queued
State 2: Stuttering
```

`Stuttering` means nothing happens again. Nothing says `start` is ever called, so a job that sits in the queue forever is a legal run. Add `"start"` to `.fair` and it passes.

## Fairness

Without fairness, a run may stop doing anything at any time. Fairness rules that out for the actions you name:

- **Weak fairness** (`.fair`): if the action stays enabled, it eventually runs. Use it for steps that nothing can block, such as a worker that is ready to go.
- **Strong fairness** (`.strong_fair`): if the action is enabled again and again, it eventually runs, even if it is disabled in between. Use it for steps that depend on something that comes and goes.

An action is *enabled* when calling it would change the state. Fairness applies to each argument list on its own, as in TLA+ (`\A a \in D: WF_vars(A(a))`): `.fair = .{"buyer"}` makes both `buyer(0)` and `buyer(1)` fair.

[examples/flap.zig](repo:examples/flap.zig) shows the difference. A message is sent only while a server is up, and the server keeps flapping:

```text
State 1: <Initial predicate>
  server = .up
  is_sent = false
State 2: <flap()>
  server = .down
...
Back to state 1: <flap()>
```

`Back to state 1` closes a loop: the run can go round it forever. `send` is enabled in every other state, so weak fairness doesn't force it. Make `send` strongly fair and the property holds.

## Constraints

A constraint stops the search where it is false. Use it to keep a model finite without changing its code:

```zig
pub fn small() bool {
    return requests <= 3;
}

pub const tla_config = .{ .constraints = .{"small"} };
```

States where `small()` is false are still checked against the rules, but tla-zig doesn't explore past them.

## Ignoring a pub fn

A `pub fn` that returns `bool` and takes no parameters is a rule, and any other is an action. If it is neither, such as a debugging helper, list it in `.ignore`.
