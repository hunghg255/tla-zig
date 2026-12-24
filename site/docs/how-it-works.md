---
title: How it works
summary: How the native engine reflects over your file at comptime, how states are stored and searched, and how the TLA+ translation is made.
---

tla-zig has four parts:

| File | What it does |
| --- | --- |
| `src/main.zig` | the CLI: reads the model, runs the engines, compares them |
| `src/model.zig` | reads the model file with `std.zig.Ast`: state, actions, rules, types |
| `src/runtime/tla.zig` | the native engine |
| `src/translate.zig` | Zig to TLA+ |

## The native engine

### Reflection at comptime

The CLI writes a small Zig project whose `main` imports your model and calls `tla.main(Model, ...)`. Everything else happens at comptime: `@typeInfo` lists the declarations of your file, and the engine picks out `pub var`s, `pub fn`s that return `void` or `!void`, and `pub fn`s that return `bool`. For each action it builds the list of every argument tuple from the [domains](doc:values) of the parameter types.

### States as numbers

A state is the values of all the `pub var`s. The engine encodes it into a flat array of integers: one slot per scalar, recursively through arrays, optionals and struct fields. A union takes a slot for its tag and enough for its largest payload, and an optional of anything larger than a scalar takes one slot to say whether it is null. Undefined bytes inside a struct are normalized (an integer is truncated to its type, an invalid enum tag becomes the first field), so the same logical state always encodes the same way.

To run an action, the engine decodes a state into your real globals, calls the function, and encodes the globals again. If nothing changed, the call was not a step.

### Breadth-first search

States are numbered in the order they are found, and a hash set maps each encoding to its number. The search takes states from a queue, runs every action instance from each, and checks every rule on each new state. Each state remembers its parent and the action that made it, which is how the shortest trace is rebuilt.

A panic in your code is caught by a custom panic handler, which records the message and the stack trace and stops the search with that state as the last one.

### Large states

States with more than 512 slots are stored as a difference from their parent: only the slots that changed. Reading a state walks the chain of parents. This is what lets three Raft nodes with a 10,000-entry log each (about 90,000 slots per state) fit in a few bytes per state. Before encoding, the engine compares the raw bytes of the globals, so an action that writes nothing costs one memory compare.

### Liveness

Temporal properties are checked on the full state graph after the search. The engine looks for a reachable cycle where the property fails forever, and that respects fairness: every weakly fair action that is enabled in the whole cycle runs in it, and every strongly fair action that is enabled somewhere in it runs in it. The counterexample is a path to the cycle and the cycle itself.

## The TLA+ translation

The translator walks the AST of each action and **executes it symbolically**. It keeps the current TLA+ expression of every state variable and local, and forks a path at each `if`, `switch` or call that can fail. Each finished path becomes one disjunct of the action:

```tla
withdraw(amount) ==
  /\ FALSE
       \/ ((~((amount = 0))) /\ (~((balance < 1)))
           /\ (Assert(0 <= (balance - amount) /\ (balance - amount) <= 255, "integer overflow (bank.zig:7)"))
           /\ (balance' = (balance - amount)))
  /\ vars' # vars
```

- Guards are the conditions of the path. A path that only returns early changes nothing and is dropped; `vars' # vars` makes "changed nothing" not a step, as in the native engine.
- Zig's safety checks become `Assert`s with the source line.
- Struct state becomes records, and writes become `[r EXCEPT !.f = v]`. A read of another field looks through the update instead of repeating it.
- Calls are inlined. Loops over constant ranges are unrolled.
- An action with parameters becomes `\E x \in D: action(x)` in `Next`, with `D` the same domain the native engine uses.

### Why `IF` and not `\/`

In an action, TLC treats `A \/ B` as two branches and explores both, even when `A` is true. Zig's `or` stops at the left side. So `p >= 3 or voted[p] != null` must not become `(p >= 3) \/ (voted[p] # NULL)`: TLC would evaluate `voted[3]` and report an error Zig never hits. When the right side can fail, the translation writes `IF p >= 3 THEN TRUE ELSE voted[p] # NULL`.

## Comparing the engines

With `--engine both`, `main.zig` parses TLC's output and compares the verdict, the distinct state count and the trace length with the native result. The two engines share no code, so agreement is strong evidence that both are right.
