---
title: Limits
summary: What tla-zig can and can't tell you, and where the state space gets too big.
---

## A pass covers the values tried

tla-zig checks every reachable state **for the domains of your types**: a `u8` parameter is tried at 0 to 3. A pass means nothing broke for those values. Choose parameter types that cover the cases that matter. See [The values tla-zig tries](doc:values).

## The model decides what is checked

tla-zig checks the actions you wrote. If the harness never delivers a message twice, a bug that needs a duplicate is not found. When you check real code, offer every action the outside world can take. See [Checking real code](doc:real-code).

## State explosion

The number of states grows quickly with the number of workers and the size of the domains. Some rough sizes:

| Model | Distinct states |
| --- | ---: |
| two buyers, one ticket | 16 |
| two-phase commit, 3 participants | 161 |
| five dining philosophers | 227,050 |

To keep a model small: use few workers, bound counters with guards or [constraints](doc:temporal-properties#constraints), and use narrow types. The search stops at `--max-states` and exits with status 2 when it doesn't finish.

## Memory

Every distinct state is stored, so memory grows with the number of states and their size. States over 512 values are stored as their difference from the previous state, which keeps large structs cheap when each step changes little.

## The native engine

- One worker thread. TLC can use several, but for most models the native engine is still faster.
- Code reached from an action runs for real: don't do I/O, allocate without freeing, or read the clock in a model. Pass time in as a parameter instead.
- Only `pub var`s of the model file are state. A `var` inside a struct or in an imported file is not put back between calls, so its value depends on the order of the search. Keep such state in the model and pass it in.
- State must be plain data. Pointers and slices in state are not supported.

## The TLA+ translation

Only one file, and only the subset listed in [What the TLA+ translation supports](doc:tla-translation). Everything the translation refuses still works with the native engine.

## Not yet

- Symmetry reduction (treating workers as interchangeable).
- Parallel search in the native engine.
