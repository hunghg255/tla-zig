---
title: CLI
summary: Every option of the tla-zig command, and what each exit status means.
---

```text
tla-zig [options] <model.zig>...
```

## Options

| Option | What it does |
| --- | --- |
| `--engine <e>` | `native` (default) runs your real Zig code. `tlc` translates to TLA+ and runs TLC. `both` runs both and compares. See [Engines](doc:engines). |
| `--max-states <n>` | stop after `n` distinct states. Default 1,000,000. |
| `--deadlock` | also report a state from which no call changes anything. See [Deadlocks](doc:concurrency#deadlocks). |
| `--call-timeout <s>` | report a call that runs longer than `s` seconds as an endless loop, with its trace. Default 10; `0` waits forever. Native engine only. |
| `--release` | build the native checker with `-OReleaseSafe`: much faster on big models, shorter stack traces. |
| `--emit-tla <dir>` | write the TLA+ module and the TLC config to `<dir>`, and stop. |
| `--explain` | show what tla-zig found in the file, and whether it translates to TLA+, then stop. |
| `--zig <path>` | the Zig compiler to use. Default: `zig`, or `$ZIG`. |
| `--tlc-jar <path>` | `tla2tools.jar`. Default: `$TLA2TOOLS_JAR`. |
| `--java <path>` | the Java executable. Default: `java`. |
| `-h`, `--help` | show the help. |
| `--version` | print the version. |

## Several models

Give more than one file, or let your shell expand `models/*_model.zig`. Each model is checked in turn, a failure doesn't stop the rest, and the command exits with the status of the first model that failed.

## Notes

A pass means little if the interesting code never ran, so tla-zig says when it didn't:

| Note | What to do |
| --- | --- |
| `tla-zig never calls f` | its arguments can't be listed: it is generic, takes a slice, a pointer or a float, or has too many combinations. Call it from an action, or remove `pub`. |
| `f only reads, and a false from it is not reported` | `f` returns `bool` but has a parameter or can return an error, so it is an action. If you meant a rule, write `pub fn f() bool` and loop inside it. |
| `f never changed the state in this search` | its guard was false in every state. That can be right, or the guard is wrong. |
| `the model has no rules` | only panics are found. |
| `the model has no actions` | only the initial states are checked. |

## Exit status

| Status | Meaning |
| --- | --- |
| 0 | no error found |
| 1 | a rule broke, the code panicked or never returned, a temporal property failed, or `--deadlock` found a deadlock |
| 2 | the search did not finish, or the code runs deeper than its TLA+ translation |
| 3 | the model could not be checked (for example, a rule changes the state), or the two engines disagree |

## `--explain`

```text
$ tla-zig --explain examples/lock.zig
lock.zig

State (2):
  holder: ?Worker = null
  in_critical: [2]bool = .{ false, false }

Actions (4):
  acquire(w: Worker) - 2 argument lists
  enter(w: Worker) - 2 argument lists
  leave(w: Worker) - 2 argument lists
  release(w: Worker) - 2 argument lists

Rules checked in every state (1):
  mutual_exclusion()

TLA+ translation: ok (--engine tlc and --engine both work)
```

Use it when the header line of a run surprises you, or before `--engine both`.

## Environment

| Variable | Used for |
| --- | --- |
| `ZIG` | the Zig compiler, when `--zig` is not given |
| `TLA2TOOLS_JAR` | `tla2tools.jar`, when `--tlc-jar` is not given |

## Cache

The native checker for each model is built in `~/.cache/tla-zig`. A second run of an unchanged model starts at once. The TLA+ files of the last TLC run are kept there too, and their folder is printed when TLC fails.
