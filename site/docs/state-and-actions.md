---
title: State and actions
summary: A model is a Zig file. Its pub vars are the state, its pub fns are the actions and rules, and everything else is ordinary code.
---

tla-zig reads a model file the same way in both engines. Nothing needs to be registered: what a declaration is follows from how it is written.

| In your file | tla-zig sees |
| --- | --- |
| `pub var x: T = value;` | state. One state is one set of values for all of them. |
| `pub var x: T = undefined;` | state that starts once from every value of `T`. |
| `pub fn name(params) T`, for any `T` | an action, called with every value its parameters can take. |
| `pub fn name() bool` | a rule, checked in every state. |
| `pub fn init(params) void` | runs once per argument list to make the initial states. |
| `pub const tla_config = .{ ... }` | properties about the future, fairness, constraints. See [Temporal properties](doc:temporal-properties). |
| anything not `pub` | a helper. Helpers can read and change state. |

## State

Each `pub var` is a state variable. Its type decides which values it can hold, and its initializer is where the search starts.

```zig
pub var balance: u8 = 3;
pub var holder: ?Worker = null;
pub var in_critical: [2]bool = .{ false, false };
```

State can be a `bool`, an integer, an enum, an optional, an array, a struct or a tagged union, nested as deep as you like (an optional holds a single value: a `bool`, an integer or an enum). See [The values tla-zig tries](doc:values).

A tagged union is state like any other type, and a union says better than a struct of optionals which data exists when:

```zig
pub const Conn = union(enum) {
    idle,
    connecting: struct { attempt: u2 },
    open: u2,
};

pub var conn: Conn = .idle;

pub fn retry() void {
    switch (conn) {
        .connecting => |*c| if (c.attempt < 3) {
            c.attempt += 1;
        },
        else => {},
    }
}
```

A trace shows it as you would write it: `conn = .idle`, `conn = .{ .open = 2 }`. Reading the payload of a field that isn't active is a panic, so it is reported. The union needs a tag: `union(enum)` or `union(SomeEnum)`.

### Starting from every value

Write `= undefined` and the search starts once from each value of the type. This is how to say "for any starting balance":

```zig
pub var balance: u2 = undefined; // starts at 0, 1, 2 and 3
```

### Building the initial states with `init`

When the initial states depend on each other, write a `pub fn init`. It runs once per argument list, and each run makes one initial state:

```zig
pub var a: u2 = 0;
pub var b: u2 = 0;

pub fn init(total: u2) void {
    a = total;
    b = 0;
}
```

## Actions

An action is any `pub fn` that is not a rule, whatever it returns. tla-zig calls it from every state it reaches, with every combination of argument values.

```zig
pub fn withdraw(amount: u2) void {
    if (amount == 0) return;
    if (balance < amount) return;
    balance -= amount;
}
```

### Functions that return a value

`tryAcquire(w: u1) bool` and `pop() ?u8` are called like any other action, and the trace shows what a call returned:

```text
State 3: <tryAcquire(1) returned false>
  held = .{ true, true }
```

A getter that changes nothing makes no steps, but it is still called in every state, so a panic in it is found. Three kinds of functions that return a value are not called, and tla-zig prints a note: generic ones, ones with a parameter that has no finite list of values (a slice, a pointer, a float), and ones with more than 1,000,000 lists of arguments. Remove `pub` from a helper, or list it in `tla_config.ignore`, to leave it out.

### Guards are early returns

A call that changes no state is not a step. So an early `return` says *when* an action is allowed: `withdraw(0)` and a withdrawal larger than the balance simply do nothing, and tla-zig moves on.

### Errors keep the state

When an action returns `error.X`, the error goes back to the caller and **the state stays as your code left it**, as in real Zig. That is how a missing `errdefer` is found:

```zig
pub fn transfer(amount: u2) error{Frozen}!void {
    if (amount == 0 or checking < amount) return;
    checking -= amount;
    // errdefer checking += amount;
    try credit(amount);
}
```

```text
State 3: <transfer(1) returned error.Frozen>
  checking = 1
  savings = 0
  is_frozen = true
```

The full example is [examples/transfer.zig](repo:examples/transfer.zig).

## Rules

A rule is a `pub fn` with no parameters that returns `bool`. It is checked in every reachable state, including the initial ones. See [Rules and panics](doc:rules-and-panics).

## Helpers

Functions that are not `pub`, and `pub` declarations that are not `var` or `fn` (types, constants), are not actions. Use them freely. Helpers may read and write the state, and actions may call them.

## Importing real code

A model can `@import` the code you want to check and call it from its actions. The native engine runs it as is; see [Checking real code](doc:real-code).
