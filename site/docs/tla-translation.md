---
title: What the TLA+ translation supports
summary: The subset of Zig that tla-zig can translate to TLA+ for the TLC engine. The native engine has no such limit.
---

The native engine runs any Zig that compiles. The translation, used by `--engine tlc`, `--engine both` and `--emit-tla`, handles the subset models are usually written in. Anything else is refused with the line it is on, for example:

```text
TLA+ translation: not possible (model.zig:27: tla-zig can't translate `nodes[i + 1 ..]` yet; check this file with --engine native)
```

`tla-zig --explain model.zig` tells you whether a file translates.

## Types

- `bool`, integers of any width, enums (also with explicit values), optionals, fixed arrays, and structs and tagged unions declared in the file, in state, parameters and locals.
- Structs become TLA+ records: `x.f`, `x.f = v`, `xs[i].f += 1`, and `.{ .f = 1 }` with default field values.
- Tagged unions become tuples, `<<"idle">>` or `<<"open", 2>>`: `.{ .open = 2 }`, `.idle`, `u == .open`, `u.open`, `std.meta.activeTag(u)` and `std.meta.Tag(U)`.
- Enums, structs and unions written in place, such as `open: struct { id: u2 }`.
- Type aliases such as `const Id = u32;`.

## Methods

- On structs and unions: `x.method()`, `S.function()`, `self: S`, `*const S` and `*S` receivers, `const Self = @This()`, `self.*`.
- Functions declared inside enums, such as `self.state.validate()`.

## Pointers and slices

- Parameters of type `*T`, `*const T`, `[]T` and `[]const T`: `swap(&xs[i], &xs[j])`, `append(&items, &len, x)`, `sum(xs[0..len])`, `contains(&.{ 1, 2 }, x)`.
- Local ones: `const node = &nodes[i];`, `const used = items[0..len];`, then `used[i]`, `used.len`, `used[1..]`, `for (used) |*x|`.
- They point to the place itself, as in Zig: two pointers to one variable see each other's writes, and so does code that names the variable.

The translation refuses a function that writes through a pointer when it is called deep inside an expression, such as in the arguments of another call. Call it in its own statement. It also refuses pointers and slices kept in state or in a struct, compared, returned, or made to point elsewhere (`s = s[1..];`).

## Control flow

- `if` and `else`, including `|v|` on optionals, and in a statement also `|*v|`.
- Actions that return a value of any of these types; the value itself is dropped.
- `switch`, as a statement and as an expression, with ranges and `else`, or covering every value without one. Prongs can capture `|x|`, and in a statement also `|*x|`.
- `for` over arrays, ranges and slices of arrays, with bounds that can change: `for (xs[0..len], 0..) |x, i|`, `for (&xs) |*x|`, `for (i + 1..len) |j|`.
- Loops, `while` included, are unrolled up to 64 times, or fewer when the conditions show that it ends sooner.
- `break`, `continue`, loop `else`, labels (`break :outer`, `continue :outer`), and loops and blocks that give a value: `blk: { ... break :blk v; }`, `for (xs) |x| { if (x > 1) break x; } else 0`.
- Calls that change state inside a condition: `if (pop()) |v|`, `while (pop()) |v|`, `if (!tryLock()) return;`, `switch (try next())`, and on either side of `and` and `or`.

## Expressions

- Arithmetic with Zig's overflow checks, wrapping (`+%`) and saturating (`+|`) operators.
- `@as`, `@intCast`, `@truncate`, `@min`, `@max`, `@divTrunc`, `@divFloor`, `@mod`, `@rem`, `@intFromBool`, `@intFromEnum`, `@backingInt`, `@splat`.
- `orelse`, `.?` (also to write, `job.?.left -= 1`), `std.math.maxInt` and `minInt`.
- Struct fields set to `undefined` and filled later.

## Calls and errors

- Calls to functions in the file, inlined, including ones that change state.
- `try`, `catch`, `catch |err|`, `if (f()) |v| ... else |err| ...`, `switch (err)`, `err == error.X`, `return error.X`, `return err`, `defer`, `errdefer`.
- An `if`, `switch`, `catch` or `orelse` whose branches give a value or leave, as in `const v = pop() catch |err| switch (err) { error.Empty => return, else => 0 };`.
- `std.debug.assert` (also through `const assert = std.debug.assert;`), `@panic`, `unreachable`.

## Not translated yet

- generic types, and unions without a tag;
- code in other files (paste it above your model to translate it);
- pointers and slices in state, in a struct or as a result, and an optional of an optional;
- an error union kept in a variable (`const r = f();`, then `r catch ...`), an error as an argument, and `while ... else |err|`;
- a labeled `switch`, recursion.

## How the translation works

Each function body is executed symbolically: every path through it becomes one disjunct of a TLA+ action, with the conditions that lead there as guards. Zig's safety checks become `Assert`s that carry the line they came from. Guards that can fail are written with `IF`, because TLC explores both sides of `\/` in an action and Zig doesn't. See [How it works](doc:how-it-works).
