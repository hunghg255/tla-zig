---
title: The values tla-zig tries
summary: Each type has a domain, the finite set of values tla-zig tries for a parameter or for state that starts undefined.
---

tla-zig can only try finitely many values. For each type it uses a fixed domain:

| Type | Values tried |
| --- | --- |
| `bool` | `false`, `true` |
| `u0` to `u3`, `i1` to `i3` | every value |
| wider integers (`u8`, `i32`, `usize`, ...) | `0..3` unsigned, `-3..3` signed |
| `enum { ... }` | every field |
| `?T` | `null` and every value of `T` |
| `[N]T` | every array of values of `T` |
| `struct { ... }` | every combination of its fields' values |
| `union(enum) { ... }` | for each field, every value of its payload |

These domains apply to **action parameters**, to **`init` parameters**, and to **state declared `= undefined`**. State that the code computes can hold any value of its type: `balance: u8` can reach 200 if your actions get it there.

## Choose the type that says what matters

Zig's arbitrary-width integers make the domain part of the type, so the type is where you say which values matter:

```zig
pub fn withdraw(amount: u2) void { ... }   // tries 0, 1, 2, 3
pub fn pick(node: u1) void { ... }         // tries 0, 1
pub fn vote(v: Vote) void { ... }          // tries each field of Vote
```

When the values that matter are not a range, use an enum. When "no value" matters, use an optional.

## A pass is a pass for these values

If tla-zig finds no error, nothing broke **for the values it tried**. A bug that needs `amount = 200` is not found when `amount` is a `u8`, because a `u8` parameter is tried at 0 to 3. Small domains find most bugs, because most bugs need a particular order of steps rather than a particular large number. But say so when you report a pass.

## Keep the state finite

The search ends when no new state can be reached. A counter that only grows never runs out of new states:

```zig
pub var requests: u32 = 0;
pub fn request() void {
    requests += 1; // a new state forever, until the u32 overflows
}
```

Cap it with a guard (`if (requests == 3) return;`) or with a [constraint](doc:temporal-properties#constraints). Otherwise the search stops at `--max-states` (1,000,000 by default), says it didn't finish, and exits with status 2.

## Undefined fields

A field left `undefined` inside a struct, such as an unused slot of a buffer, is read as some fixed valid value: `false`, `0`, the first enum field, `null`, the first field of a union. Two states that differ only in a slot nobody reads are then the same state.
