---
title: Benchmarks
summary: How long the engines take on the same model, and when to use --release.
---

## Five dining philosophers

[examples/philosophers.zig](repo:examples/philosophers.zig): 227,050 distinct states, 864,331 states generated. Both engines report exactly these counts. Wall time including startup, one worker:

| Engine | Time |
| --- | ---: |
| TLC 2.19 on the translation | 11.0 s |
| tla-zig native, Debug | 2.6 s |
| tla-zig native, `--release` | 0.16 s |

The native times don't include the first build of the checker, which is cached in `~/.cache/tla-zig`.

## Real code

| Model | Distinct states | Time |
| --- | ---: | ---: |
| two-phase commit, 3 participants, no error | 161 | 1.1 s |
| two-phase commit, duplicate vote | 41 | 1.2 s |
| Raft, 3 nodes, late vote (about 90,000 slots per state) | 28 | 1.1 s |
| Raft, 5 nodes, two leaders (`--release`) | 801 | 24 s |

These times include building the checker. For a state of a few values the build dominates; for big states the search does.

## When to use `--release`

Debug builds check every operation and don't inline, which makes them slow on big models. `--release` builds the checker with ReleaseSafe: Zig's safety checks stay on, so panics are still found, but stack traces are shorter. Use it once a model takes more than a few seconds.

## Measuring

```shell
zig build -Doptimize=ReleaseSafe
time ./zig-out/bin/tla-zig --release examples/philosophers.zig
TLA2TOOLS_JAR=~/tla2tools.jar time ./zig-out/bin/tla-zig --engine tlc examples/philosophers.zig
```
