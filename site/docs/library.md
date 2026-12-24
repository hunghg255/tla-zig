---
title: Use it in zig build test
summary: The native engine is also a Zig module. Check a model from a test, and fail the build when a rule breaks.
---

## Add the dependency

```shell
zig fetch --save git+https://github.com/hunghg255/tla-zig
```

Then import the `tla` module in your `build.zig`:

```zig
const tla_zig = b.dependency("tla_zig", .{ .target = target, .optimize = optimize });

const tests = b.addTest(.{ .root_module = b.createModule(.{
    .root_source_file = b.path("src/model_test.zig"),
    .target = target,
    .optimize = optimize,
    .imports = &.{.{ .name = "tla", .module = tla_zig.module("tla") }},
}) });
```

## Check a model in a test

```zig
const std = @import("std");
const tla = @import("tla");

test "the bank never overdraws" {
    try tla.expectPass(@import("bank_model.zig"), .{});
}
```

`expectPass` fails the test unless the model passes. In a test, a panic in the model fails the test with Zig's usual stack trace; the CLI reports it with the steps that lead to it instead.

## Inspect the outcome

`tla.check` returns the outcome, so a test can expect a failure too:

```zig
test "the lock is broken" {
    var buf: [4096]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    const out = try tla.check(@import("lock.zig"), std.testing.allocator, &w, .{});
    try std.testing.expectEqual(tla.Verdict.invariant, out.verdict);
    try std.testing.expectEqualStrings("mutual_exclusion", out.name);
    try std.testing.expectEqual(6, out.trace_len);
}
```

| Field of `Outcome` | Meaning |
| --- | --- |
| `verdict` | `.pass`, `.invariant`, `.panic`, `.property` or `.incomplete` |
| `name` | the rule or property that broke |
| `distinct` | distinct states found |
| `generated` | states generated |
| `trace_len` | states in the counterexample, 0 on a pass |
| `depth` | depth of the search |

| Field of `Options` | Default |
| --- | --- |
| `max_states` | 1,000,000 |
| `any_vars` | state variables that start from every value, like `= undefined` in the CLI |
| `model_name` | `"model"`, used in the report |
| `stats` | `true`: print the statistics lines |

`check` restores the model's variables when it is done, so later tests see the initial values.

## In CI

The CLI's exit status works in any CI. The repository's own workflow runs every model on both engines:

```shell
zig build
zig build test
TLA2TOOLS_JAR=$RUNNER_TEMP/tla2tools.jar ./tests/check-models.sh
```
