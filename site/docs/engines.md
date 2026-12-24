---
title: Engines
summary: The native engine runs your real Zig. The TLC engine checks a TLA+ translation with the official model checker. Both must give the same answer.
---

| Engine | What it runs | Needs |
| --- | --- | --- |
| `native` (default) | your real Zig code, in a checker built around your file | Zig |
| `tlc` | TLC, the official TLA+ checker, on a TLA+ translation of your file | Java, `tla2tools.jar` |
| `both` | both, then compares the answers | both |

## Native

tla-zig generates a small Zig program that imports your model, and builds it. Comptime reflection finds the state, actions and rules; the program then searches the state space breadth first.

Because it runs your code, it checks exactly what a Debug build checks: overflow, bounds, `unreachable`, `assert`, `.?` on null. It handles any Zig that compiles, including code from other files and the standard library.

```shell
tla-zig model.zig
tla-zig --release model.zig   # build with ReleaseSafe: faster on big models
```

## TLC

tla-zig translates your file to a TLA+ module and a TLC config, then runs TLC on them. Zig's safety checks become `Assert`s with the line they came from:

```tla
withdraw(amount) ==
  /\ (~((amount = 0))) /\ (~((balance < 1)))
  /\ Assert(0 <= (balance - amount) /\ (balance - amount) <= 255, "integer overflow (bank.zig:7)")
  /\ balance' = (balance - amount)
```

To see the translation without running it:

```shell
tla-zig --emit-tla out/ examples/bank.zig
```

This writes `out/bank.tla` and `out/bank.cfg`. You can open them in the TLA+ Toolbox or the VS Code extension, and use other TLA+ tools on them.

The translation handles the part of Zig that models are usually written in. See [What the TLA+ translation supports](doc:tla-translation).

## Both

```shell
tla-zig --engine both examples/bank.zig
```

```text
Error: withdraw(3) panicked: integer overflow
...
TLC on the TLA+ translation:
Error: The first argument of Assert evaluated to FALSE; the second argument was:
"integer overflow (bank.zig:7)"
6 states generated, 4 distinct states found, 2 states left on queue.

Both engines agree: the code panics, after 2 states.
```

The two engines must agree on three things: the verdict, the number of distinct states, and the length of the shortest counterexample. If they don't, tla-zig reports a **tla-zig bug** and exits with status 3. It never picks one answer.

This is a strong check of tla-zig itself. The native engine and TLC share no code, so a translation mistake almost always shows up as a disagreement. Running both on real code is how the [`\/` guard bug](doc:bugs-found#what-real-code-taught-tla-zig) was found.

## Which one to use

- Day to day: `native`. It is fast and checks everything Zig checks.
- In CI on models that translate: `both`, to check tla-zig as well as your code.
- To go further with TLA+ (proofs, refinement, other checkers such as Apalache): `--emit-tla`.
