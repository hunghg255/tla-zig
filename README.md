# tla-zig

**Find the bugs your Zig tests miss.**

Docs: https://hunghg255.github.io/tla-zig/ ([Tiếng Việt](https://hunghg255.github.io/tla-zig/vi/))

Try it in your browser: https://hunghg255.github.io/tla-zig/playground/

tla-zig is formal verification for Zig. A test checks one situation you thought of. tla-zig checks all of them: every input, every order of calls, every interleaving of the steps of two workers. When a rule you wrote can break, or your code can panic, it shows you the shortest list of calls that does it.

It is the Zig counterpart of [TLA-ts](https://github.com/aidenybai/tla-ts) and [tla-py](https://github.com/theexperiencecompany/tla-py), built on [TLA+](https://lamport.azurewebsites.net/tla/tla.html) and its model checker TLC.

```text
$ tla-zig examples/tickets.zig
Checking tickets.zig: 3 state variables, 1 action (2 with arguments), 1 rule, 1 initial state.

Error: buyer(1) panicked: integer overflow
Error: The behavior up to this point is:
State 1: <Initial predicate>
  tickets = 1
  sold = 0
  step = .{ .check, .check }
State 2: <buyer(0)>
  ...
State 6: <buyer(1)>
  tickets = 0
  sold = 1
  step = .{ .done, .take }
State 7: <buyer(1)> panics: integer overflow

Where it panicked:
examples/tickets.zig:23:21: 0x120c60f in buyer (tickets.zig)
            tickets -= 1;
                    ^
```

Both buyers saw one ticket left, so it was sold twice, and in Zig that is a crash: `tickets -= 1` overflows a `u8`.

## Install

You need [Zig 0.17](https://ziglang.org/download/). Java 11+ is only needed for the TLC engine.

```shell
git clone https://github.com/hunghg255/tla-zig
cd tla-zig
zig build -Doptimize=ReleaseSafe
./zig-out/bin/tla-zig examples/bank.zig
```

Or give your coding agent this:

> Read docs/llms.txt in the tla-zig repository, then use tla-zig to formally verify the Zig code in this project. Show me each violation with the steps that cause it, and ask before you change any code.

## How it works

1. **Write a model.** A plain Zig file: `pub var`s are the state, `pub fn ...() bool` are the rules, and every other `pub fn` is an action.
2. **Run tla-zig.** It tries every action with every value of its parameters, from every state it reaches, breadth first, and checks every rule in every state.
3. **Get the steps.** The first broken rule or panic comes with the shortest sequence of calls that causes it.

tla-zig has two engines, and they report the same thing:

| Engine | What it runs | Needs |
| --- | --- | --- |
| `native` (default) | Your real Zig code. tla-zig builds a checker around your file with comptime reflection: Zig's own safety checks (overflow, bounds, `unreachable`, `.?` on null) are found exactly as they happen in Debug builds. | Zig |
| `tlc` | TLC, the official TLA+ checker, on a TLA+ translation of your file. Zig's safety checks become `Assert`s. | Java, `tla2tools.jar` |
| `both` | Both, and compares: the same verdict, the same number of distinct states, the same length of the shortest counterexample. A disagreement is reported as a tla-zig bug, never as an answer. | both |

## Example

```zig
// bank.zig
pub var balance: u8 = 3;

pub fn withdraw(amount: u2) void {
    if (amount == 0) return;
    if (balance < 1) return; // bug: should be `balance < amount`
    balance -= amount;
}

pub fn deposit(amount: u2) void {
    if (balance + amount > 3) return;
    balance += amount;
}

pub fn never_overdrawn() bool {
    return balance <= 3;
}
```

```text
$ tla-zig --engine both examples/bank.zig
Error: withdraw(3) panicked: integer overflow
Error: The behavior up to this point is:
State 1: <Initial predicate>
  balance = 3
State 2: <withdraw(1)>
  balance = 2
State 3: <withdraw(3)> panics: integer overflow
...
TLC on the TLA+ translation:
Error: The first argument of Assert evaluated to FALSE; the second argument was:
"integer overflow (bank.zig:7)"
6 states generated, 4 distinct states found, 2 states left on queue.

Both engines agree: the code panics, after 2 states.
```

More in [`examples/`](examples): a race for the last ticket, a lock released by the wrong worker, a transfer that loses money without `errdefer`, a job that never finishes, and a benchmark.

## Writing models

A model is an ordinary Zig file. tla-zig reads it with the same rules in both engines:

| In your file | tla-zig sees |
| --- | --- |
| `pub var x: T = value;` | state. A state is one set of values for all of them. |
| `pub var x: T = undefined;` | state that starts once from every value of `T`. |
| `pub fn name(params) T`, for any `T` | an action, called with every value its parameters can take. A call that changes nothing is not a step: an early `return` says *when* an action is allowed. |
| `pub fn name() bool` | a rule, checked in every state. |
| `pub fn init(params) void` | runs once per argument list to make the initial states. |
| a panic | a bug: integer overflow, index out of bounds, `unreachable`, `std.debug.assert`, `@panic`, `.?` on null, division by zero. |
| `return error.X` | the error goes back to the caller and **the state stays as your code left it**, as in real Zig. So a missing `errdefer` is found (see [`examples/transfer.zig`](examples/transfer.zig)). |
| anything not `pub` | a helper. Helpers can read and change state. |

Concurrency is modeled the way TLA+ does it: give each worker a program counter and make one action run one step of one worker (see [`examples/tickets.zig`](examples/tickets.zig)).

### The values tla-zig tries

| Type | Values tried |
| --- | --- |
| `bool` | `false`, `true` |
| `u0`…`u3`, `i1`…`i3` | every value |
| wider integers (`u8`, `i32`, `usize`, …) | `0..3` unsigned, `-3..3` signed |
| `enum { ... }` | every field |
| `?T` | `null` and every value of `T` |
| `[N]T` | every array of values of `T` |
| `struct { ... }` | every combination of its fields' values |
| `union(enum) { ... }` | for each field, every value of its payload |

Zig's arbitrary-width integers make the domain part of the type: `amount: u2` tries 0, 1, 2 and 3. Use an enum when the values that matter are not a range. A pass means nothing broke **for these values**.

State can be any struct or tagged union of these. Structs and unions declared in the model file, with their methods, are checked by both engines (see [`tests/models/struct_methods.zig`](tests/models/struct_methods.zig)). Structs from other files and the standard library are checked by the native engine: a vendored ring buffer, `std.bit_set.IntegerBitSet`, `std.EnumSet`, `std.EnumArray`, `std.atomic.Value`. Import the code you want to check and call it from actions; tla-zig doesn't need it to be written for model checking (see [Testing on real code](#testing-on-real-code)). Fields left `undefined` inside a struct (an unused buffer slot) are read as some fixed valid value. Large states are fine: a model whose state is over 512 slots stores each state as its difference from the state before it, so three Raft nodes with a 10,000-entry log each (about 90,000 slots) take a few bytes per state.

Keep the state finite: a counter that only grows never runs out of new states. Cap it with a guard or a constraint. Otherwise the search stops at `--max-states` (1,000,000 by default) and says it didn't finish.

### Properties about the future

Zig has no decorators, so a `tla_config` declaration names the functions:

```zig
pub const tla_config = .{
    .constraints = .{"small"},          // stop searching where small() is false
    .fair = .{"finish"},                // weak fairness: run it if it stays enabled
    .strong_fair = .{"send"},           // strong fairness: run it if it is enabled again and again
    .eventually = .{"finishes"},        // <>finishes
    .always_eventually = .{"green"},    // []<>green
    .eventually_always = .{"settled"},  // <>[]settled
    .leads_to = .{.{ "running", "done" }}, // running ~> done
    .ignore = .{"debugDump"},           // a pub fn that is not an action or rule
};
```

A function named there is not also checked as a rule. Fairness applies to each argument list separately, as in TLA+ (`\A a \in D: WF_vars(A(a))`). Temporal violations come with a lasso: a path into a loop, ending in `Back to state k` or `Stuttering`.

```text
$ tla-zig examples/job.zig
Error: Temporal property finishes (eventually) was violated.
Error: The following behavior constitutes a counter-example:
State 1: <Initial predicate>
  status = .queued
State 2: Stuttering
```

Nothing says `start` is ever called, so a job that sits in the queue forever is a legal run. Mark `start` fair too and it passes.

## CLI

```text
tla-zig [options] <model.zig>...

  --engine <e>       native (default), tlc or both
  --max-states <n>   stop after n distinct states (default 1000000)
  --deadlock         also report a state from which no call changes anything
  --call-timeout <s> report a call that runs longer than s seconds as an
                     endless loop, native engine (default 10, 0: never)
  --release          build the native checker with -OReleaseSafe (much faster
                     on big models, shorter stack traces)
  --emit-tla <dir>   write the TLA+ module and TLC config to <dir>
  --explain          show what tla-zig found in the file and stop
  --zig <path>       the zig compiler to use (default: zig, or $ZIG)
  --tlc-jar <path>   tla2tools.jar (default: $TLA2TOOLS_JAR)
  --java <path>      the java executable (default: java)
```

Exit status: 0 no error found, 1 a rule broke or the code panicked, 2 the search did not finish, 3 the model could not be checked (or the two engines disagree).

The native checker is built with `zig build` in `~/.cache/tla-zig`, so a second run of an unchanged model starts at once.

## Use it in `zig build test`

The native engine is also a library. Add this repository as a dependency, import the `tla` module, and check a model in a test:

```zig
const std = @import("std");
const tla = @import("tla");

test "the bank never overdraws" {
    try tla.expectPass(@import("bank_model.zig"), .{});
}
```

`tla.check(Model, gpa, writer, options)` returns the outcome (verdict, broken rule, distinct states, trace length) and restores the model's variables afterwards. In a test, a panic in the model fails the test with Zig's usual stack trace; the CLI reports it with the steps that lead to it.

## What the TLA+ translation supports

The native engine runs any Zig that compiles. The translation (used by `--engine tlc|both` and `--emit-tla`) handles the subset models are usually written in, and names the line of anything else:

- `bool`, integers of any width, enums (also with explicit values), optionals, fixed arrays, structs and tagged unions declared in the file, in state, parameters and locals. Structs become TLA+ records: `x.f`, `x.f = v`, `xs[i].f += 1`, `.{ .f = 1 }` with default field values. Tagged unions become tuples, `<<"open", 2>>`: literals, `==` with a tag, `u.f`, `switch` with `|x|` and `|*x|`, `std.meta.activeTag` and `std.meta.Tag`
- methods of those structs: `x.method()`, `S.function()`, `self: S`, `*const S` and `*S` receivers, `const Self = @This()`, `self.*`. Pointer and slice parameters and locals (`*T`, `[]const T`, `const used = items[0..len];`) point to the place itself, as in Zig. The translation refuses a function that changes state or writes through a pointer when it is called in the index of the place being assigned (`xs[next()] = 1`) or in a struct or array literal
- functions declared inside enums (`self.state.validate()`), type aliases (`const Id = u32;`), `const assert = std.debug.assert;`, local pointers to a place (`const node = &nodes[i];`), struct fields set to `undefined` and filled later
- `if`/`else` (with `|v|` and `|*v|` on optionals of any of these types), `switch` (statements and expressions, ranges, `else`), `for` over arrays, ranges and slices of arrays (`for (xs[0..len]) |*x|`), `while` (also `while (pop()) |v|`; unrolled up to 64 times), `break` and `continue` (also with a label or a value, `blk: { ... break :blk v; }`), loop `else`
- arithmetic with Zig's overflow checks, wrapping (`+%`) and saturating (`+|`) operators, `@as`, `@intCast`, `@truncate`, `@min`, `@max`, `@divTrunc`, `@divFloor`, `@mod`, `@rem`, `@intFromBool`, `@intFromEnum`, `@splat`, `orelse`, `.?`
- calls to functions in the file (inlined, including ones that change state), `try`, `catch` and `catch |err|`, `if (f()) |v| ... else |err| ...`, `switch (err)`, `return error.X`, `defer`, `errdefer`, `std.debug.assert`, `@panic`, `unreachable`, `std.math.maxInt`/`minInt`

Not translated yet: generic types, code in other files (the native engine checks it; paste the file above your model to translate it), pointers and slices in state or as a result, error unions kept in a variable, labeled `switch`. Recursion is translated down to a limited depth (at most 40 calls, fewer when each call makes several); a run that goes deeper is reported as such, never as a pass. `tla-zig --explain file.zig` tells you whether a file translates.

## Testing on real code

- [`tests/tlaplus/`](tests/tlaplus): Zig ports of DieHard, TwoPhase (two-phase commit) and MissionariesAndCannibals from [tlaplus/Examples](https://github.com/tlaplus/Examples). Both engines agree with each other, and TLC on the original specs finds the same distinct state counts (14, 288, 61) and the same trace lengths.
- [`tests/realworld/ring_buffer_check.zig`](tests/realworld/ring_buffer_check.zig): checks the ring buffer from [TheAlgorithms/Zig](https://github.com/TheAlgorithms/Zig) (`tiger_style/ring_buffer.zig`, vendored unmodified) against a plain queue: 5,856 distinct states, no error. Four bugs planted by hand in that file (an off-by-one wrap in `push`, a wrong wrap in `peekBack` and in `get`, `clear` forgetting `tail`) were each found in 3 to 5 steps, with the line in the ring buffer that failed.
- [`tests/realworld/tpc_*.zig`](tests/realworld): drive `tiger_style/two_phase_commit.zig` from TheAlgorithms/Zig, vendored unmodified, with a coordinator and three participants. With every message delivered once and in order, the protocol is correct (161 distinct states). Two bugs show up as soon as the network is realistic:
  - a vote delivered twice, arriving after the coordinator timed out and aborted, trips `assert(self.state == .preparing)` in `recordVote` (4 steps);
  - `recordVote` accepts `.no_response`, counts it, and leaves the slot open, so the participant votes again and `votes_received` passes `participant_count` (5 steps).
- [`tests/realworld/raft_*.zig`](tests/realworld): drive `tiger_style/raft_consensus.zig`, vendored unmodified (each node holds a 10,000-entry log), with a harness that grants votes the way Raft's RequestVote does:
  - a vote reply that reaches a node that already won trips `assert(self.state == .candidate)` in `receiveVote` (3 steps, 3 nodes);
  - `receiveVote` doesn't remember who voted, so a duplicated reply counts twice: with 5 nodes, two nodes lead term 2 (6 steps), breaking Raft's election safety.
- Pasted into one file with its harness, the two-phase commit and the 3-node Raft model translate to TLA+, and TLC agrees with the native engine on each result.
- [`tests/realworld/std_containers.zig`](tests/realworld/std_containers.zig) and [`bit_set_count.zig`](tests/realworld/bit_set_count.zig): state in standard library types.

## Benchmarks

Five dining philosophers (`examples/philosophers.zig`), 227,050 distinct states, 864,331 states generated. Both engines report exactly these counts. Wall time including startup, one worker:

| Engine | Time |
| --- | ---: |
| TLC 2.19 on the translation | 11.0 s |
| tla-zig native, Debug | 2.6 s |
| tla-zig native, `--release` | 0.16 s |

## Development

```shell
zig build                 # build tla-zig
zig build test            # unit tests of the native engine
./tests/cli/check.sh      # what the command says, and its exit status
./tests/check-models.sh   # every model listed in an expected.txt
```

With `TLA2TOOLS_JAR` set, `check-models.sh` runs every model on both engines and fails if they disagree.

Layout:

- `src/runtime/tla.zig`: the native engine (comptime reflection, BFS, fair-cycle search for liveness)
- `src/model.zig`: reads a model file with `std.zig.Ast`
- `src/translate.zig`: Zig to TLA+, by symbolic execution of each function body
- `src/main.zig`: the CLI

## License

MIT
