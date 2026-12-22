---
title: Quickstart
summary: Write a model of a race for the last ticket, run tla-zig, and read the run that breaks it.
---

You can follow along in the [playground](../../playground/#example=tickets), which runs in your browser.

## 1. Write the model

Two buyers want the last ticket. Each buyer checks that a ticket is left, pays, and then takes it. Those are three separate steps, and the other buyer can run between any two of them.

A model is a normal Zig file. Save this as `tickets.zig`:

```zig
pub const Step = enum { check, pay, take, done };

pub var tickets: u8 = 1;
pub var sold: u8 = 0;
pub var step: [2]Step = @splat(.check);

/// One step of buyer `b`.
pub fn buyer(b: u1) void {
    switch (step[b]) {
        .check => step[b] = if (tickets > 0) .pay else .done,
        .pay => step[b] = .take, // say, waiting for the payment
        .take => {
            tickets -= 1;
            sold += 1;
            step[b] = .done;
        },
        .done => {},
    }
}

/// The rule: never sell more tickets than there were.
pub fn never_oversold() bool {
    return sold <= 1;
}
```

The parts tla-zig looks for:

- the three `pub var`s are the **state**;
- `buyer` is an **action**. Its parameter `b: u1` can be 0 or 1, so tla-zig calls `buyer(0)` and `buyer(1)` from every state;
- `never_oversold` returns `bool`, so it is a **rule**, checked in every state.

## 2. Run it

```shell
tla-zig tickets.zig
```

## 3. Read the result

```text
Checking tickets.zig: 3 state variables, 1 action (2 with arguments), 1 rule, 1 initial state.

Error: buyer(1) panicked: integer overflow
Error: The behavior up to this point is:
State 1: <Initial predicate>
  tickets = 1
  sold = 0
  step = .{ .check, .check }
State 2: <buyer(0)>
  tickets = 1
  sold = 0
  step = .{ .pay, .check }
State 3: <buyer(0)>
  tickets = 1
  sold = 0
  step = .{ .take, .check }
State 4: <buyer(1)>
  tickets = 1
  sold = 0
  step = .{ .take, .pay }
State 5: <buyer(0)>
  tickets = 0
  sold = 1
  step = .{ .done, .pay }
State 6: <buyer(1)>
  tickets = 0
  sold = 1
  step = .{ .done, .take }
State 7: <buyer(1)> panics: integer overflow

Where it panicked:
tickets.zig:23:21: 0x122a51f in buyer (tickets.zig)
            tickets -= 1;
                    ^
```

Buyer 0 checks and pays. Buyer 1 checks while buyer 0 is paying, and still sees one ticket. Both take it. In Zig, selling it twice is a crash, because `tickets -= 1` overflows a `u8`. The rule `never_oversold` never got a chance to fail: the panic came first, and tla-zig reports whichever happens first.

## 4. Fix it and check again

Make the check and the take one step. Taking the ticket in `.check`, before paying, is one fix:

```zig
.check => {
    if (tickets == 0) {
        step[b] = .done;
        return;
    }
    tickets -= 1;
    step[b] = .pay;
},
.pay => step[b] = .take,
.take => {
    sold += 1;
    step[b] = .done;
},
```

Run tla-zig again and it reports no error. That pass covers every interleaving of the two buyers, not just the ones a test would try.

## Next

- [State and actions](doc:state-and-actions): everything a model file can contain.
- [Concurrency](doc:concurrency): more about modeling workers with program counters.
- [Reading a failure](doc:reading-a-failure): each part of the output.
