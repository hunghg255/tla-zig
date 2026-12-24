//! tla-zig native engine.
//!
//! An explicit-state model checker that runs your real Zig code. It uses
//! comptime reflection over a model file to find:
//!
//!   * state      every `pub var` in the file
//!   * actions    every `pub fn` that returns `void` or `!void`
//!   * rules      every `pub fn` with no parameters that returns `bool`
//!
//! and then explores every order of every action call, with every value
//! the parameters can take, breadth first. A broken rule comes with the
//! shortest list of calls that breaks it. A panic (integer overflow,
//! `unreachable`, an index out of bounds, `@panic`, `.?` on null) is a bug
//! and comes with a trace too.
//!
//! The search is the same one TLC runs on the TLA+ translation that the
//! `tla-zig` CLI writes, and the two report the same number of distinct
//! states on every model that passes.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

pub const version = "0.1.0";

// ---------------------------------------------------------------------------
// Options and results
// ---------------------------------------------------------------------------

pub const Options = struct {
    /// Stop with `incomplete` once this many distinct states are found.
    max_states: usize = 1_000_000,
    /// State variables declared `= undefined`: the search starts once from
    /// each value of their type.
    any_vars: []const []const u8 = &.{},
    /// Name of the model, used in the report header.
    model_name: []const u8 = "model",
    /// Print the summary lines (states generated, depth, ...).
    stats: bool = true,
    /// Print one machine-readable line at the end, for the CLI.
    machine: bool = false,
    /// Report a state from which no call changes anything.
    deadlock: bool = false,
};

/// `invalid`: the model can't be checked as written (a rule changes the
/// state), so there is no answer.
pub const Verdict = enum { pass, invariant, panic, property, deadlock, incomplete, invalid };

pub const Outcome = struct {
    verdict: Verdict,
    /// Name of the broken invariant or property, if any.
    name: []const u8 = "",
    distinct: usize = 0,
    generated: usize = 0,
    /// Number of states in the counterexample (0 when it passes).
    trace_len: usize = 0,
    depth: usize = 0,
};

// ---------------------------------------------------------------------------
// Value domains: the values tla-zig tries for a type
// ---------------------------------------------------------------------------

/// Integers of 3 bits or fewer are tried in full. Wider ones are tried at
/// 0..3 (unsigned) or -3..3 (signed). Use a narrow type such as `u2`, or an
/// enum, to say exactly which values matter.
pub fn intRange(comptime T: type) struct { lo: i64, hi: i64 } {
    const info = @typeInfo(T).int;
    if (info.bits <= 3) return .{ .lo = std.math.minInt(T), .hi = std.math.maxInt(T) };
    return if (info.signedness == .signed) .{ .lo = -3, .hi = 3 } else .{ .lo = 0, .hi = 3 };
}

pub fn domain(comptime T: type) []const T {
    return comptime domainOf(T);
}

fn domainOf(comptime T: type) []const T {
    comptime {
        @setEvalBranchQuota(100_000);
        switch (@typeInfo(T)) {
            .bool => return &[_]bool{ false, true },
            .int => {
                const r = intRange(T);
                var arr: [r.hi - r.lo + 1]T = undefined;
                for (&arr, 0..) |*v, i| v.* = @intCast(r.lo + @as(i64, @intCast(i)));
                const final = arr;
                return &final;
            },
            .@"enum" => |e| {
                var arr: [e.field_names.len]T = undefined;
                for (e.field_names, 0..) |n, i| arr[i] = @field(T, n);
                const final = arr;
                return &final;
            },
            .optional => |o| {
                const d = domain(o.child);
                var arr: [d.len + 1]T = undefined;
                arr[0] = null;
                for (d, 1..) |v, i| arr[i] = v;
                const final = arr;
                return &final;
            },
            .array => |a| {
                const d = domain(a.child);
                var total: usize = 1;
                for (0..a.len) |_| total *= d.len;
                var arr: [total]T = undefined;
                for (0..total) |i| {
                    var rest = i;
                    for (0..a.len) |k| {
                        arr[i][k] = d[rest % d.len];
                        rest /= d.len;
                    }
                }
                const final = arr;
                return &final;
            },
            .@"struct", .@"union" => {
                var arr: [domainLen(T)]T = undefined;
                for (&arr, 0..) |*v, i| v.* = valueAt(T, i);
                const final = arr;
                return &final;
            },
            else => @compileError("tla-zig: no finite set of values for type " ++ @typeName(T) ++
                "; use bool, an integer type, an enum, an optional, an array, a struct or a tagged union of these"),
        }
    }
}

/// The fields of struct `T` that hold state: every field but `comptime` ones.
fn stateFields(comptime T: type) []const usize {
    return comptime stateFieldsOf(T);
}

fn stateFieldsOf(comptime T: type) []const usize {
    comptime {
        const info = @typeInfo(T).@"struct";
        var out: []const usize = &.{};
        for (info.field_attrs, 0..) |attr, i| {
            if (!attr.@"comptime") out = out ++ .{i};
        }
        return out;
    }
}

/// How many values tla-zig tries for `T`.
pub fn domainLen(comptime T: type) usize {
    return switch (@typeInfo(T)) {
        .bool => 2,
        .int => blk: {
            const r = intRange(T);
            break :blk @intCast(r.hi - r.lo + 1);
        },
        .@"enum" => |e| e.field_names.len,
        .optional => |o| domainLen(o.child) + 1,
        .array => |a| std.math.pow(usize, domainLen(a.child), a.len),
        .@"struct" => |s| blk: {
            var n: usize = 1;
            inline for (comptime stateFields(T)) |f| n *= domainLen(s.field_types[f]);
            break :blk n;
        },
        // No payload: `idle` in `union(enum) { idle, active: u2 }`.
        .void => 1,
        .@"union" => |u| blk: {
            requireTag(T);
            var n: usize = 0;
            inline for (u.field_types) |F| n += domainLen(F);
            break :blk n;
        },
        else => @compileError("tla-zig: no finite set of values for type " ++ @typeName(T) ++
            "; use bool, an integer type, an enum, an optional, an array, a struct or a tagged union of these"),
    };
}

fn requireTag(comptime T: type) void {
    if (@typeInfo(T).@"union".tag_type == null) @compileError("tla-zig: " ++ @typeName(T) ++
        " has no tag, so its active field is unknown; write `union(enum)`");
}

/// A function that returns a value is called only if it has at most this
/// many lists of arguments: it may be a helper that happens to be `pub`.
pub const max_value_combos = 1_000_000;

/// How many values `T` has, without a compile error for a type that has no
/// finite list (null). Stops counting past `max_value_combos`.
fn domainSize(comptime T: type) ?usize {
    comptime {
        const n: usize = switch (@typeInfo(T)) {
            .bool, .int, .@"enum" => domainLen(T),
            .optional => |o| (domainSize(o.child) orelse return null) + 1,
            .array => |a| blk: {
                const child = domainSize(a.child) orelse return null;
                if (child < 2) break :blk if (a.len == 0) 1 else child;
                var n: usize = 1;
                for (0..a.len) |_| {
                    n *= child;
                    if (n > max_value_combos) break;
                }
                break :blk n;
            },
            .@"struct" => |s| blk: {
                var n: usize = 1;
                for (stateFields(T)) |f| n = @min(n * (domainSize(s.field_types[f]) orelse return null), max_value_combos + 1);
                break :blk n;
            },
            .void => 1,
            .@"union" => |u| blk: {
                if (u.tag_type == null) return null;
                var n: usize = 0;
                for (u.field_types) |F| n = @min(n + (domainSize(F) orelse return null), max_value_combos + 1);
                break :blk n;
            },
            else => return null,
        };
        return @min(n, max_value_combos + 1);
    }
}

/// The `i`th value tla-zig tries for `T`, in the order of `domain(T)`.
pub fn valueAt(comptime T: type, i: usize) T {
    switch (@typeInfo(T)) {
        .bool => return i == 1,
        .int => return @intCast(intRange(T).lo + @as(i64, @intCast(i))),
        .@"enum" => |e| {
            inline for (e.field_names, 0..) |n, k| {
                if (k == i) return @field(T, n);
            }
            unreachable;
        },
        .optional => |o| return if (i == 0) null else valueAt(o.child, i - 1),
        .array => |a| {
            var r: T = undefined;
            var rest = i;
            const d = domainLen(a.child);
            for (0..a.len) |k| {
                r[k] = valueAt(a.child, rest % d);
                rest /= d;
            }
            return r;
        },
        .@"struct" => |s| {
            var r: T = undefined;
            var rest = i;
            inline for (comptime stateFields(T)) |f| {
                const F = s.field_types[f];
                const d = domainLen(F);
                @field(r, s.field_names[f]) = valueAt(F, rest % d);
                rest /= d;
            }
            return r;
        },
        .void => return {},
        .@"union" => |u| {
            var rest = i;
            inline for (u.field_names, u.field_types) |n, F| {
                const d = domainLen(F);
                if (rest < d) return @unionInit(T, n, valueAt(F, rest));
                rest -= d;
            }
            unreachable;
        },
        else => comptime unreachable,
    }
}

// ---------------------------------------------------------------------------
// State encoding: every scalar becomes one i64 slot
// ---------------------------------------------------------------------------

const null_slot: i64 = std.math.minInt(i64);

fn isScalar(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .bool, .int, .@"enum" => true,
        else => false,
    };
}

fn slotCount(comptime T: type) usize {
    return switch (@typeInfo(T)) {
        .bool, .int, .@"enum" => 1,
        // Null is a value of its own in a scalar's slot. Anything larger gets
        // a slot that says whether it is there.
        .optional => |o| if (isScalar(o.child)) 1 else 1 + slotCount(o.child),
        .array => |a| a.len * slotCount(a.child),
        .@"struct" => |s| blk: {
            var n: usize = 0;
            inline for (comptime stateFields(T)) |f| n += slotCount(s.field_types[f]);
            break :blk n;
        },
        .void => 0,
        // The active field's index, then room for the largest payload.
        .@"union" => |u| blk: {
            requireTag(T);
            var n: usize = 0;
            inline for (u.field_types) |F| n = @max(n, slotCount(F));
            break :blk 1 + n;
        },
        else => @compileError("tla-zig: state of type " ++ @typeName(T) ++
            " is not supported; use bool, an integer type, an enum, an optional, an array, a struct or a tagged union of these"),
    };
}

/// Encodes one scalar. A value left `undefined` inside a larger value (such
/// as `.buffer = undefined` in a struct) can hold bits outside its type; it
/// is read as some valid value of the type, the same one every time.
fn encodeScalar(comptime T: type, v: T) i64 {
    return switch (@typeInfo(T)) {
        .bool => @intFromBool(v),
        .int => |i| if (i.bits == 64 and i.signedness == .unsigned)
            @bitCast(v)
        else if (i.bits == 64)
            v
        else blk: {
            const wide: u64 = @bitCast(@as(i64, @intCast(v)));
            const U = @Int(.unsigned, i.bits);
            const t: T = @bitCast(@as(U, @truncate(wide)));
            break :blk t;
        },
        .@"enum" => |e| blk: {
            const raw = @backingInt(v);
            inline for (e.field_names) |n| {
                if (raw == @backingInt(@field(T, n))) break :blk @intCast(raw);
            }
            if (e.mode == .nonexhaustive) break :blk @intCast(raw);
            break :blk @intCast(@backingInt(@field(T, e.field_names[0])));
        },
        else => unreachable,
    };
}

fn decodeScalar(comptime T: type, s: i64) T {
    return switch (@typeInfo(T)) {
        .bool => s != 0,
        .int => |i| if (i.bits == 64 and i.signedness == .unsigned) @bitCast(s) else @intCast(s),
        .@"enum" => @fromBackingInt(@intCast(s)),
        else => unreachable,
    };
}

/// The slots of one fixed value of `T`.
fn encodeBlank(comptime T: type, out: []i64) void {
    switch (@typeInfo(T)) {
        .@"enum" => |e| out[0] = encodeScalar(T, @field(T, e.field_names[0])),
        .optional => |o| if (comptime isScalar(o.child)) {
            out[0] = null_slot;
        } else @memset(out, 0),
        .array => |a| {
            const k = comptime slotCount(a.child);
            for (0..a.len) |i| encodeBlank(a.child, out[i * k ..][0..k]);
        },
        .@"struct" => |s| {
            comptime var at: usize = 0;
            inline for (comptime stateFields(T)) |f| {
                const k = comptime slotCount(s.field_types[f]);
                encodeBlank(s.field_types[f], out[at .. at + k]);
                at += k;
            }
        },
        .@"union" => |u| {
            @memset(out, 0);
            encodeBlank(u.field_types[0], out[1 .. 1 + comptime slotCount(u.field_types[0])]);
        },
        .void => {},
        else => out[0] = 0,
    }
}

fn encode(comptime T: type, v: *const T, out: []i64) void {
    switch (@typeInfo(T)) {
        .optional => |o| if (comptime isScalar(o.child)) {
            out[0] = if (v.*) |x| encodeScalar(o.child, x) else null_slot;
        } else if (v.*) |*x| {
            out[0] = 1;
            encode(o.child, x, out[1..]);
        } else @memset(out, 0),
        .array => |a| {
            // A runtime loop: an array can hold thousands of elements.
            const k = comptime slotCount(a.child);
            for (v, 0..) |*e, i| encode(a.child, e, out[i * k ..][0..k]);
        },
        .@"struct" => |s| {
            comptime var at: usize = 0;
            inline for (comptime stateFields(T)) |f| {
                const F = s.field_types[f];
                const k = comptime slotCount(F);
                if (s.layout == .@"packed") {
                    // No plain pointers into a packed struct; its fields are small.
                    const x: F = @field(v.*, s.field_names[f]);
                    encode(F, &x, out[at .. at + k]);
                } else encode(F, &@field(v, s.field_names[f]), out[at .. at + k]);
                at += k;
            }
        },
        .void => {},
        .@"union" => |u| {
            const raw = @backingInt(@as(u.tag_type.?, v.*));
            // The rest stays 0, so equal values have equal slots.
            @memset(out, 0);
            inline for (u.field_names, u.field_types, 0..) |n, F, i| {
                if (raw == @backingInt(@field(u.tag_type.?, n))) {
                    out[0] = i;
                    encode(F, &@field(v, n), out[1 .. 1 + comptime slotCount(F)]);
                    return;
                }
            }
            encodeBlank(T, out); // left `undefined`
        },
        else => out[0] = encodeScalar(T, v.*),
    }
}

/// Decodes into `r` in place, so a large value never sits on the stack.
fn decode(comptime T: type, r: *T, in: []const i64) void {
    switch (@typeInfo(T)) {
        .optional => |o| if (comptime isScalar(o.child)) {
            r.* = if (in[0] == null_slot) null else decodeScalar(o.child, in[0]);
        } else if (in[0] == 0) {
            r.* = null;
        } else {
            // Built elsewhere than on the stack, as it can be large.
            const payload = struct {
                var value: o.child = undefined;
            };
            decode(o.child, &payload.value, in[1..]);
            r.* = payload.value;
        },
        .array => |a| {
            const k = comptime slotCount(a.child);
            for (r, 0..) |*e, i| decode(a.child, e, in[i * k ..][0..k]);
        },
        .@"struct" => |s| {
            comptime var at: usize = 0;
            inline for (comptime stateFields(T)) |f| {
                const F = s.field_types[f];
                const k = comptime slotCount(F);
                if (s.layout == .@"packed") {
                    var x: F = undefined;
                    decode(F, &x, in[at .. at + k]);
                    @field(r, s.field_names[f]) = x;
                } else decode(F, &@field(r, s.field_names[f]), in[at .. at + k]);
                at += k;
            }
        },
        .void => {},
        .@"union" => |u| inline for (u.field_names, u.field_types, 0..) |n, F, i| {
            if (in[0] == i) {
                r.* = @unionInit(T, n, undefined);
                decode(F, &@field(r, n), in[1 .. 1 + comptime slotCount(F)]);
                return;
            }
        },
        else => r.* = decodeScalar(T, in[0]),
    }
}

pub fn formatValue(comptime T: type, v: T, w: *Writer) Writer.Error!void {
    switch (@typeInfo(T)) {
        .bool => try w.print("{}", .{v}),
        .int => try w.print("{d}", .{v}),
        .@"enum" => try w.print(".{s}", .{@tagName(v)}),
        .optional => |o| if (v) |x| try formatValue(o.child, x, w) else try w.writeAll("null"),
        .array => |a| {
            // A run of 4 or more equal elements prints once, as `x ** n`.
            try w.writeAll(".{ ");
            var i: usize = 0;
            while (i < a.len) {
                var run: usize = 1;
                while (i + run < a.len and std.meta.eql(v[i], v[i + run])) run += 1;
                if (i > 0) try w.writeAll(", ");
                if (run >= 4) {
                    try formatValue(a.child, v[i], w);
                    try w.print(" ** {d}", .{run});
                    i += run;
                } else {
                    try formatValue(a.child, v[i], w);
                    i += 1;
                }
            }
            try w.writeAll(" }");
        },
        .@"struct" => |s| {
            try w.writeAll(".{");
            inline for (comptime stateFields(T), 0..) |f, i| {
                try w.print("{s} .{s} = ", .{ if (i > 0) "," else "", s.field_names[f] });
                try formatValue(s.field_types[f], @field(v, s.field_names[f]), w);
            }
            try w.writeAll(" }");
        },
        .@"union" => switch (v) {
            inline else => |x, tag| if (@TypeOf(x) == void)
                try w.print(".{s}", .{@tagName(tag)})
            else {
                try w.print(".{{ .{s} = ", .{@tagName(tag)});
                try formatValue(@TypeOf(x), x, w);
                try w.writeAll(" }");
            },
        },
        else => try w.writeAll("?"),
    }
}

// ---------------------------------------------------------------------------
// Reading a model with comptime reflection
// ---------------------------------------------------------------------------

fn configList(comptime M: type, comptime key: []const u8) []const []const u8 {
    comptime {
        if (!@hasDecl(M, "tla_config")) return &.{};
        const cfg = M.tla_config;
        if (!@hasField(@TypeOf(cfg), key)) return &.{};
        const list = @field(cfg, key);
        var out: []const []const u8 = &.{};
        for (@typeInfo(@TypeOf(list)).@"struct".field_names) |f| out = out ++ .{@as([]const u8, @field(list, f))};
        return out;
    }
}

const LeadsTo = struct { p: []const u8, q: []const u8 };

fn configLeadsTo(comptime M: type) []const LeadsTo {
    comptime {
        if (!@hasDecl(M, "tla_config")) return &.{};
        const cfg = M.tla_config;
        if (!@hasField(@TypeOf(cfg), "leads_to")) return &.{};
        const list = cfg.leads_to;
        var out: []const LeadsTo = &.{};
        for (@typeInfo(@TypeOf(list)).@"struct".field_names) |f| {
            const pair = @field(list, f);
            out = out ++ .{LeadsTo{ .p = pair[0], .q = pair[1] }};
        }
        return out;
    }
}

fn contains(comptime list: []const []const u8, comptime name: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, name)) return true;
    return false;
}

pub const PropertyKind = enum { eventually, always_eventually, eventually_always, leads_to };

const Property = struct { kind: PropertyKind, p: []const u8, q: []const u8 = "" };

pub fn Reflect(comptime M: type) type {
    return struct {
        pub const constraints = configList(M, "constraints");
        pub const fair = configList(M, "fair");
        pub const strong_fair = configList(M, "strong_fair");
        const ignored = configList(M, "ignore");

        pub const properties: []const Property = blk: {
            var out: []const Property = &.{};
            for (configList(M, "eventually")) |p| out = out ++ .{Property{ .kind = .eventually, .p = p }};
            for (configList(M, "always_eventually")) |p| out = out ++ .{Property{ .kind = .always_eventually, .p = p }};
            for (configList(M, "eventually_always")) |p| out = out ++ .{Property{ .kind = .eventually_always, .p = p }};
            for (configLeadsTo(M)) |l| out = out ++ .{Property{ .kind = .leads_to, .p = l.p, .q = l.q }};
            break :blk out;
        };

        fn usedByConfig(comptime name: []const u8) bool {
            if (contains(constraints, name) or contains(ignored, name)) return true;
            for (properties) |p| if (std.mem.eql(u8, p.p, name) or std.mem.eql(u8, p.q, name)) return true;
            return false;
        }

        pub const vars: []const [:0]const u8 = blk: {
            var out: []const [:0]const u8 = &.{};
            for (@typeInfo(M).@"struct".decl_names) |d| {
                const T = @TypeOf(@field(M, d));
                if (T == type) continue;
                if (@typeInfo(@TypeOf(&@field(M, d))).pointer.attrs.@"const") continue;
                out = out ++ .{d};
            }
            break :blk out;
        };

        fn isFn(comptime d: []const u8) bool {
            return @typeInfo(@TypeOf(@field(M, d))) == .@"fn";
        }

        /// What a function returns when it returns no error.
        fn Payload(comptime F: type) type {
            const Ret = @typeInfo(F).@"fn".return_type.?;
            return switch (@typeInfo(Ret)) {
                .error_union => |e| e.payload,
                else => Ret,
            };
        }

        const Kind = enum { action, rule, other, no_values, too_many };

        /// What the public function `d` is to the checker.
        fn kindOf(comptime d: []const u8) Kind {
            comptime {
                @setEvalBranchQuota(1_000_000);
                if (std.mem.eql(u8, d, "init") or std.mem.eql(u8, d, "main") or contains(ignored, d)) return .other;
                const F = @TypeOf(@field(M, d));
                const info = @typeInfo(F).@"fn";
                if (info.is_generic) return .other;
                if (info.param_types.len == 0 and info.return_type == bool) return if (usedByConfig(d)) .other else .rule;
                switch (@typeInfo(Payload(F))) {
                    // An action must take values tla-zig can list: say so
                    // with a compile error.
                    .void => {
                        for (info.param_types) |P| _ = domainLen(P.?);
                        return .action;
                    },
                    .noreturn, .type, .comptime_int, .comptime_float => return .other,
                    else => {},
                }
                var n: usize = 1;
                for (info.param_types) |P| n = @min(n * (domainSize(P.?) orelse return .no_values), max_value_combos + 1);
                return if (n > max_value_combos) .too_many else .action;
            }
        }

        fn ofKind(comptime kind: Kind) []const [:0]const u8 {
            comptime {
                var out: []const [:0]const u8 = &.{};
                for (@typeInfo(M).@"struct".decl_names) |d| {
                    if (isFn(d) and kindOf(d) == kind) out = out ++ .{d};
                }
                return out;
            }
        }

        /// Every public function that isn't a rule, whatever it returns.
        pub const actions = ofKind(.action);
        pub const invariants = ofKind(.rule);
        /// Functions that return a value and can't be called: a parameter
        /// has no finite list of values, or there are too many.
        const no_values = ofKind(.no_values);
        const too_many = ofKind(.too_many);

        pub const slots: usize = blk: {
            var n: usize = 0;
            for (vars) |v| n += slotCount(@TypeOf(@field(M, v)));
            break :blk n;
        };

        pub const offsets: [vars.len]usize = blk: {
            var out: [vars.len]usize = undefined;
            var n: usize = 0;
            for (vars, 0..) |v, i| {
                out[i] = n;
                n += slotCount(@TypeOf(@field(M, v)));
            }
            break :blk out;
        };

        pub fn comboCount(comptime F: type) usize {
            var n: usize = 1;
            inline for (@typeInfo(F).@"fn".param_types) |P| n *= domainLen(P.?);
            return n;
        }

        /// Every action, with every list of arguments, gets one instance id.
        pub const instance_starts: [actions.len + 1]usize = blk: {
            var out: [actions.len + 1]usize = undefined;
            var n: usize = 0;
            for (actions, 0..) |a, i| {
                out[i] = n;
                n += comboCount(@TypeOf(@field(M, a)));
            }
            out[actions.len] = n;
            break :blk out;
        };
        pub const instance_count = instance_starts[actions.len];

        pub fn argsFor(comptime F: type, combo: usize) std.meta.ArgsTuple(F) {
            var args: std.meta.ArgsTuple(F) = undefined;
            var rest = combo;
            inline for (@typeInfo(F).@"fn".param_types, 0..) |P, i| {
                const d = domainLen(P.?);
                args[i] = valueAt(P.?, rest % d);
                rest /= d;
            }
            return args;
        }
    };
}

// ---------------------------------------------------------------------------
// Panic reporting
// ---------------------------------------------------------------------------

var panic_report: ?*const fn ([]const u8) void = null;
var in_panic = false;

/// Install in the root file of a program that calls `check`:
///
///     pub const panic = tla.panic;
///
/// A panic while the checker runs your code is then reported as a bug in
/// the model, with the steps that lead to it.
pub const panic = std.debug.FullPanic(onPanic);

pub fn onPanic(msg: []const u8, first_trace_addr: ?usize) noreturn {
    if (!in_panic) {
        in_panic = true;
        if (panic_report) |report| {
            report(msg);
            std.debug.print("\nZig stack trace of the panic:\n", .{});
            std.debug.dumpCurrentStackTrace(.{ .first_address = first_trace_addr orelse @returnAddress() });
            std.process.exit(1);
        }
    }
    std.debug.defaultPanic(msg, first_trace_addr);
}

/// Install in the root file, next to `panic`, as
///
///     pub const debug = struct {
///         pub const handleSegfault = tla.handleSegfault;
///     };
///
/// A segmentation fault in your code, such as recursion that never ends, is
/// then reported with the steps that lead to it.
pub fn handleSegfault(addr: ?usize, name: []const u8, ctx: ?std.debug.CpuContextPtr) noreturn {
    if (!in_panic) {
        in_panic = true;
        if (panic_report) |report| {
            report("segmentation fault (a bad pointer, or recursion that never ends)");
            std.debug.print("\nZig stack trace of the panic:\n", .{});
            // Endless recursion repeats one frame: a few are enough.
            var addrs: [8]usize = undefined;
            const trace = std.debug.captureCurrentStackTrace(.{ .context = ctx, .allow_unsafe_unwind = true }, &addrs);
            std.debug.dumpStackTrace(&trace);
            std.process.exit(1);
        }
    }
    std.debug.defaultHandleSegfault(addr, name, ctx);
}

/// Watches for a call into the model that never returns. Only the CLI's
/// driver starts it: it ends the process.
const Watchdog = struct {
    /// Odd while a call into the model is running.
    var tick: std.atomic.Value(u64) = .init(0);
    var expired: std.atomic.Value(bool) = .init(false);
    var on = false;

    fn enter() void {
        if (on) tick.store(tick.raw + 1, .seq_cst);
    }

    fn leave() void {
        if (!on) return;
        tick.store(tick.raw + 1, .seq_cst);
        // The watchdog is reading the checker's state: stay out of its way.
        while (expired.load(.seq_cst)) std.atomic.spinLoopHint();
    }

    fn watch(io: std.Io, seconds: u32) void {
        const polls = @as(u64, seconds) * 5;
        var last: u64 = 0;
        var same: u64 = 0;
        while (true) {
            io.sleep(.fromMilliseconds(200), .awake) catch return;
            const now = tick.load(.seq_cst);
            if (now != last or now % 2 == 0) {
                last = now;
                same = 0;
                continue;
            }
            same += 1;
            if (same < polls) continue;
            expired.store(true, .seq_cst);
            if (tick.load(.seq_cst) != now) {
                expired.store(false, .seq_cst);
                continue;
            }
            if (hang_report) |report| report(seconds);
            std.process.exit(1);
        }
    }
};

var hang_report: ?*const fn (u32) void = null;

fn plural(w: *Writer, n: usize, noun: []const u8) Writer.Error!void {
    if (n == 1) return w.print("1 {s}", .{noun});
    if (std.mem.endsWith(u8, noun, "y")) return w.print("{d} {s}ies", .{ n, noun[0 .. noun.len - 1] });
    return w.print("{d} {s}s", .{ n, noun });
}

// ---------------------------------------------------------------------------
// The checker
// ---------------------------------------------------------------------------

const no_parent = std.math.maxInt(u32);

pub fn Checker(comptime M: type) type {
    const R = Reflect(M);
    const N = R.slots;
    // Large states (a model with a log or buffer of thousands of entries)
    // are stored as their differences from the parent state.
    const compact = N > 512;

    return struct {
        const Self = @This();

        gpa: Allocator,
        out: *Writer,
        opts: Options,

        /// Full mode: every state's slots, one after another.
        full: std.ArrayList(i64) = .empty,
        /// Compact mode: the first state in full, then each state as the
        /// slots where it differs from its parent (or, with no parent, from
        /// the first state).
        base: []i64 = &.{},
        delta_off: std.ArrayList(u32) = .empty,
        delta_slot: std.ArrayList(u32) = .empty,
        delta_val: std.ArrayList(i64) = .empty,
        chain: std.ArrayList(u32) = .empty,
        hashes: std.ArrayList(u64) = .empty,
        count: u32 = 0,
        /// Work buffers of N slots each.
        bufs: []i64 = &.{},
        raw: []u8 = &.{},
        parent: std.ArrayList(u32) = .empty,
        via: std.ArrayList(u32) = .empty,
        depth: std.ArrayList(u32) = .empty,
        cut: std.ArrayList(bool) = .empty,
        /// What the action that made each state returned: an error, or a
        /// value worth showing. Each text is stored once, in `texts`.
        results: std.ArrayList(?[]const u8) = .empty,
        texts: std.StringHashMapUnmanaged(void) = .empty,
        seen: std.HashMapUnmanaged(u32, void, IdCtx, std.hash_map.default_max_load_percentage) = .empty,
        edges: std.ArrayList(Edge) = .empty,
        generated: usize = 0,
        cut_count: usize = 0,
        max_depth: u32 = 0,

        // What the checker is doing, for the panic report.
        cur_state: u32 = no_parent,
        cur_inst: u32 = no_parent,
        cur_phase: enum { initial, action, rule } = .initial,
        cur_rule: []const u8 = "",
        /// A rule that changed the state, if one did.
        bad_rule: ?[]const u8 = null,
        /// Which actions changed the state at least once.
        fired: [R.actions.len]bool = @splat(false),
        const Edge = struct { from: u32, to: u32, inst: u32 };

        var active: ?*Self = null;

        pub fn init(gpa: Allocator, out: *Writer, opts: Options) Self {
            return .{ .gpa = gpa, .out = out, .opts = opts };
        }

        pub fn deinit(self: *Self) void {
            self.full.deinit(self.gpa);
            self.gpa.free(self.base);
            self.delta_off.deinit(self.gpa);
            self.delta_slot.deinit(self.gpa);
            self.delta_val.deinit(self.gpa);
            self.chain.deinit(self.gpa);
            self.hashes.deinit(self.gpa);
            self.gpa.free(self.bufs);
            self.gpa.free(self.raw);
            self.parent.deinit(self.gpa);
            self.via.deinit(self.gpa);
            self.depth.deinit(self.gpa);
            self.cut.deinit(self.gpa);
            self.results.deinit(self.gpa);
            var it = self.texts.keyIterator();
            while (it.next()) |k| self.gpa.free(k.*);
            self.texts.deinit(self.gpa);
            self.seen.deinit(self.gpa);
            self.edges.deinit(self.gpa);
        }

        // -- state <-> globals ------------------------------------------------

        // -- stored states ----------------------------------------------------

        const IdCtx = struct {
            c: *const Self,
            pub fn hash(ctx: IdCtx, id: u32) u64 {
                return ctx.c.hashes.items[id];
            }
            pub fn eql(_: IdCtx, a: u32, b: u32) bool {
                return a == b;
            }
        };

        const SlotsCtx = struct {
            c: *Self,
            pub fn hash(_: SlotsCtx, s: []const i64) u64 {
                return hashSlots(s);
            }
            pub fn eql(ctx: SlotsCtx, s: []const i64, id: u32) bool {
                if (ctx.c.hashes.items[id] != hashSlots(s)) return false;
                return std.mem.eql(i64, s, ctx.c.stateAt(id, ctx.c.buf(.scratch)));
            }
        };

        fn hashSlots(s: []const i64) u64 {
            return std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(s));
        }

        const Buf = enum { snapshot, base, start, cur, next, scratch, view };

        fn buf(self: *Self, b: Buf) []i64 {
            const i = @backingInt(b);
            return self.bufs[i * N ..][0..N];
        }

        /// The slots of state `id`. In full mode a view of the store, valid
        /// until the next `add`; in compact mode rebuilt into `out`.
        fn stateAt(self: *Self, id: u32, out: []i64) []const i64 {
            if (!compact) return self.full.items[@as(usize, id) * N ..][0..N];
            self.chain.clearRetainingCapacity();
            var x = id;
            while (x != no_parent) : (x = self.parent.items[x]) self.chain.append(self.gpa, x) catch @panic("out of memory");
            @memcpy(out, self.base);
            var i = self.chain.items.len;
            while (i > 0) {
                i -= 1;
                const sid = self.chain.items[i];
                const lo = self.delta_off.items[sid];
                const hi = self.delta_off.items[sid + 1];
                for (self.delta_slot.items[lo..hi], self.delta_val.items[lo..hi]) |slot, v| out[slot] = v;
            }
            return out;
        }

        /// Stores state `s`, whose parent's slots are `from` (or the first
        /// state's, for a state with no parent).
        fn store(self: *Self, s: []const i64, from: ?[]const i64, h: u64) !u32 {
            const id = self.count;
            self.count += 1;
            try self.hashes.append(self.gpa, h);
            if (!compact) {
                try self.full.appendSlice(self.gpa, s);
                return id;
            }
            if (self.base.len == 0) self.base = try self.gpa.dupe(i64, s);
            if (self.delta_off.items.len == 0) try self.delta_off.append(self.gpa, 0);
            const ref = from orelse self.base;
            for (s, ref, 0..) |a, b, slot| if (a != b) {
                try self.delta_slot.append(self.gpa, @intCast(slot));
                try self.delta_val.append(self.gpa, a);
            };
            try self.delta_off.append(self.gpa, @intCast(self.delta_slot.items.len));
            return id;
        }

        /// The bytes of every state variable, one after another.
        const raw_size = blk: {
            var n: usize = 0;
            for (R.vars) |v| n += @sizeOf(@TypeOf(@field(M, v)));
            break :blk n;
        };

        fn rawSave(out: []u8) void {
            var at: usize = 0;
            inline for (R.vars) |v| {
                const b = std.mem.asBytes(&@field(M, v));
                @memcpy(out[at..][0..b.len], b);
                at += b.len;
            }
        }

        fn rawLoad(in: []const u8) void {
            var at: usize = 0;
            inline for (R.vars) |v| {
                const b = std.mem.asBytes(&@field(M, v));
                @memcpy(b, in[at..][0..b.len]);
                at += b.len;
            }
        }

        fn rawSame(in: []const u8) bool {
            var at: usize = 0;
            inline for (R.vars) |v| {
                const b = std.mem.asBytes(&@field(M, v));
                if (!std.mem.eql(u8, b, in[at..][0..b.len])) return false;
                at += b.len;
            }
            return true;
        }

        fn load(s: []const i64) void {
            inline for (R.vars, 0..) |v, i| {
                const T = @TypeOf(@field(M, v));
                decode(T, &@field(M, v), s[R.offsets[i] .. R.offsets[i] + slotCount(T)]);
            }
        }

        fn save(s: []i64) void {
            inline for (R.vars, 0..) |v, i| {
                const T = @TypeOf(@field(M, v));
                encode(T, &@field(M, v), s[R.offsets[i] .. R.offsets[i] + slotCount(T)]);
            }
        }

        // -- calling the model -------------------------------------------------

        fn actionOf(inst: u32) usize {
            var a: usize = 0;
            while (R.instance_starts[a + 1] <= inst) a += 1;
            return a;
        }

        /// Runs one action instance on the loaded state. Returns the error
        /// it returned, if any.
        fn callInstance(inst: u32) ?anyerror {
            Watchdog.enter();
            defer Watchdog.leave();
            const a = actionOf(inst);
            inline for (R.actions, 0..) |name, ai| {
                if (ai == a) {
                    const f = @field(M, name);
                    const F = @TypeOf(f);
                    const args = R.argsFor(F, inst - R.instance_starts[ai]);
                    const Ret = @typeInfo(F).@"fn".return_type.?;
                    const v = if (@typeInfo(Ret) == .error_union)
                        @call(.auto, f, args) catch |err| return err
                    else
                        @call(.auto, f, args);
                    if (comptime shown(@TypeOf(v))) Returned(ai).value = v;
                    return null;
                }
            }
            unreachable;
        }

        /// The value action `ai` returned last.
        fn Returned(comptime ai: usize) type {
            return struct {
                var value: R.Payload(@TypeOf(@field(M, R.actions[ai]))) = undefined;
            };
        }

        /// Whether a trace shows a returned value of type `T`: only small
        /// ones, which can't hold pointers or undefined fields.
        fn shown(comptime T: type) bool {
            return switch (@typeInfo(T)) {
                .bool, .int => true,
                .@"enum" => |e| e.mode == .exhaustive,
                .optional => |o| @typeInfo(o.child) != .optional and shown(o.child),
                else => false,
            };
        }

        /// What the last call, of instance `inst`, returned, for the trace.
        fn resultText(self: *Self, inst: u32, err: ?anyerror) !?[]const u8 {
            var b: [256]u8 = undefined;
            var w: Writer = .fixed(&b);
            const a = actionOf(inst);
            if (err) |e| {
                w.print("error.{s}", .{@errorName(e)}) catch return null;
            } else inline for (R.actions, 0..) |name, ai| if (ai == a) {
                const T = R.Payload(@TypeOf(@field(M, name)));
                if (comptime !shown(T)) return null;
                formatValue(T, Returned(ai).value, &w) catch return null;
            };
            const gop = try self.texts.getOrPut(self.gpa, w.buffered());
            if (!gop.found_existing) {
                gop.key_ptr.* = self.gpa.dupe(u8, w.buffered()) catch |e| {
                    self.texts.removeByPtr(gop.key_ptr);
                    return e;
                };
            }
            return gop.key_ptr.*;
        }

        fn writeLabel(w: *Writer, inst: u32) Writer.Error!void {
            const a = actionOf(inst);
            inline for (R.actions, 0..) |name, ai| {
                if (ai == a) {
                    const F = @TypeOf(@field(M, name));
                    const args = R.argsFor(F, inst - R.instance_starts[ai]);
                    try w.print("{s}(", .{name});
                    inline for (@typeInfo(F).@"fn".param_types, 0..) |P, i| {
                        if (i > 0) try w.writeAll(", ");
                        try formatValue(P.?, args[i], w);
                    }
                    try w.writeAll(")");
                }
            }
        }

        fn callRule(comptime name: []const u8) bool {
            return @field(M, name)();
        }

        fn ruleByName(name: []const u8) bool {
            inline for (@typeInfo(M).@"struct".decl_names) |d| {
                const T = @TypeOf(@field(M, d));
                if (@typeInfo(T) == .@"fn") {
                    const info = @typeInfo(T).@"fn";
                    if (!info.is_generic and info.param_types.len == 0 and info.return_type == bool) {
                        if (std.mem.eql(u8, d, name)) return @field(M, d)();
                    }
                }
            }
            unreachable;
        }

        /// Checks every invariant on the loaded state; returns the first broken one.
        fn brokenInvariant(self: *Self) ?[]const u8 {
            self.cur_phase = .rule;
            defer self.cur_phase = .action;
            Watchdog.enter();
            defer Watchdog.leave();
            inline for (R.invariants) |name| {
                self.cur_rule = name;
                if (!callRule(name)) return name;
            }
            return null;
        }

        fn inModel(self: *Self) bool {
            self.cur_phase = .rule;
            defer self.cur_phase = .action;
            Watchdog.enter();
            defer Watchdog.leave();
            inline for (R.constraints) |name| {
                self.cur_rule = name;
                if (!ruleByName(name)) return false;
            }
            return true;
        }

        /// A rule must only read: a change it makes would be lost, and the
        /// function was likely meant as an action. Finds the rule that
        /// changed the state since `rawSave(before)`.
        fn findBadRule(self: *Self, before: []const u8) void {
            self.cur_phase = .rule;
            defer self.cur_phase = .action;
            inline for (.{ R.invariants, R.constraints }) |list| inline for (list) |name| {
                rawLoad(before);
                self.cur_rule = name;
                _ = ruleByName(name);
                if (!rawSame(before)) {
                    self.bad_rule = name;
                    return;
                }
            };
        }

        fn badRule(self: *Self, name: []const u8) !Outcome {
            try self.out.print(
                \\Error: Rule {s} changes the state.
                \\A `pub fn` with no parameters that returns `bool` is a rule, and a rule only reads.
                \\If {s} is an action, call it from one: `pub fn do() void {{ _ = {s}(); }}`, and remove its `pub`.
                \\
            , .{ name, name, name });
            return self.finish(.{ .verdict = .invalid, .name = name });
        }

        // -- reporting ---------------------------------------------------------

        fn writeState(self: *Self, s: []const i64) Writer.Error!void {
            const w = self.out;
            inline for (R.vars, 0..) |v, i| {
                const T = @TypeOf(@field(M, v));
                try w.print("  {s} = ", .{v});
                // Static storage: a decoded value can be too large for the stack.
                const Tmp = struct {
                    var value: T = undefined;
                };
                decode(T, &Tmp.value, s[R.offsets[i] .. R.offsets[i] + slotCount(T)]);
                try formatValue(T, Tmp.value, w);
                try w.writeAll("\n");
            }
        }

        fn pathTo(self: *Self, id: u32) ![]u32 {
            var path: std.ArrayList(u32) = .empty;
            var cur = id;
            while (cur != no_parent) : (cur = self.parent.items[cur]) try path.append(self.gpa, cur);
            std.mem.reverse(u32, path.items);
            return path.toOwnedSlice(self.gpa);
        }

        fn writeStep(self: *Self, number: usize, id: u32) !void {
            const w = self.out;
            if (self.via.items[id] == no_parent) {
                try w.print("State {d}: <Initial predicate>\n", .{number});
            } else {
                try w.print("State {d}: <", .{number});
                try writeLabel(w, self.via.items[id]);
                if (self.results.items[id]) |r| try w.print(" returned {s}", .{r});
                try w.writeAll(">\n");
            }
            try self.writeState(self.stateAt(id, self.buf(.view)));
        }

        fn writeTrace(self: *Self, id: u32) !usize {
            const path = try self.pathTo(id);
            defer self.gpa.free(path);
            try self.out.writeAll("Error: The behavior up to this point is:\n");
            for (path, 1..) |sid, n| try self.writeStep(n, sid);
            return path.len;
        }

        fn writeStats(self: *Self, left: usize) !void {
            if (!self.opts.stats) return;
            try self.out.print("{d} states generated, {d} distinct states found, {d} states left on queue.\n", .{
                self.generated, self.distinct(), left,
            });
            try self.out.print("The depth of the complete state graph search is {d}.\n", .{self.max_depth + 1});
        }

        fn distinct(self: *Self) usize {
            return self.count - self.cut_count;
        }

        fn finish(self: *Self, outcome: Outcome) !Outcome {
            var o = outcome;
            o.distinct = self.distinct();
            o.generated = self.generated;
            o.depth = self.max_depth + 1;
            if (self.opts.machine) {
                try self.out.print("@@tla-zig verdict={s} name={s} distinct={d} generated={d} trace={d} depth={d}\n", .{
                    @tagName(o.verdict), if (o.name.len == 0) "-" else o.name, o.distinct, o.generated, o.trace_len, o.depth,
                });
            }
            try self.out.flush();
            load(self.buf(.snapshot));
            active = null;
            panic_report = null;
            hang_report = null;
            return o;
        }

        fn reportPanic(msg: []const u8) void {
            reportStop("panicked: ", "panics: ", msg);
        }

        fn reportHang(seconds: u32) void {
            var b: [64]u8 = undefined;
            const msg = std.fmt.bufPrint(&b, "after {d} s (an endless loop?)", .{seconds}) catch unreachable;
            reportStop("did not return ", "does not return ", msg);
        }

        fn reportStop(did: []const u8, does: []const u8, msg: []const u8) void {
            const self = active.?;
            const w = self.out;
            var trace: usize = 0;
            w.writeAll("\n") catch {};
            switch (self.cur_phase) {
                .initial => {
                    w.print("Error: computing the initial states {s}{s}\n", .{ did, msg }) catch {};
                },
                .rule => {
                    w.print("Error: {s}() {s}{s}\n", .{ self.cur_rule, did, msg }) catch {};
                    if (self.cur_state != no_parent) trace = self.writeTrace(self.cur_state) catch 0;
                },
                .action => {
                    w.print("Error: ", .{}) catch {};
                    writeLabel(w, self.cur_inst) catch {};
                    w.print(" {s}{s}\n", .{ did, msg }) catch {};
                    trace = self.writeTrace(self.cur_state) catch 0;
                    w.print("State {d}: <", .{trace + 1}) catch {};
                    writeLabel(w, self.cur_inst) catch {};
                    w.print("> {s}{s}\n", .{ does, msg }) catch {};
                },
            }
            const left = if (self.cur_phase == .action and self.cur_state != no_parent) self.count - self.cur_state - 1 else 0;
            self.writeStats(left) catch {};
            if (self.opts.machine) {
                w.print("@@tla-zig verdict=panic name=- distinct={d} generated={d} trace={d} depth={d}\n", .{
                    self.distinct(), self.generated, trace, self.max_depth + 1,
                }) catch {};
            }
            w.flush() catch {};
        }

        // -- the search --------------------------------------------------------

        const Added = struct { id: u32, is_new: bool };

        /// Adds state `s`, reached from `parent_id`, whose slots are `from`.
        fn add(self: *Self, s: []const i64, from: ?[]const i64, parent_id: u32, inst: u32) !Added {
            const h = hashSlots(s);
            const gop = try self.seen.getOrPutContextAdapted(self.gpa, s, SlotsCtx{ .c = self }, IdCtx{ .c = self });
            if (gop.found_existing) return .{ .id = gop.key_ptr.*, .is_new = false };
            const id = try self.store(s, from, h);
            gop.key_ptr.* = id;
            try self.parent.append(self.gpa, parent_id);
            try self.via.append(self.gpa, inst);
            const d: u32 = if (parent_id == no_parent) 0 else self.depth.items[parent_id] + 1;
            try self.depth.append(self.gpa, d);
            try self.cut.append(self.gpa, false);
            try self.results.append(self.gpa, null);
            if (d > self.max_depth) self.max_depth = d;
            return .{ .id = id, .is_new = true };
        }

        /// Checks a new state: invariants first, then the constraints.
        /// Returns the broken invariant, if any.
        fn checkNew(self: *Self, id: u32) ?[]const u8 {
            self.cur_state = id;
            const before = self.raw[raw_size..];
            rawSave(before);
            const broken = self.brokenInvariant();
            const in_model = broken != null or self.inModel();
            if (!rawSame(before)) self.findBadRule(before);
            if (broken) |name| return name;
            if (!in_model) {
                self.cut.items[id] = true;
                self.cut_count += 1;
            }
            return null;
        }

        fn header(self: *Self, initial: usize) !void {
            const w = self.out;
            try w.print("Checking {s}: ", .{self.opts.model_name});
            try plural(w, R.vars.len, "state variable");
            try w.writeAll(", ");
            try plural(w, R.actions.len, "action");
            try w.print(" ({d} with arguments), ", .{R.instance_count});
            try plural(w, R.invariants.len, "rule");
            if (R.properties.len > 0) {
                try w.writeAll(", ");
                try plural(w, R.properties.len, "temporal property");
            }
            try w.writeAll(", ");
            try plural(w, initial, "initial state");
            try w.writeAll(".\n");
            for (R.no_values) |name| try w.print("Note: tla-zig never calls {s}: a parameter has no finite list of values.\n", .{name});
            for (R.too_many) |name| try w.print("Note: tla-zig never calls {s}: it has more than {d} lists of arguments.\n", .{ name, max_value_combos });
        }

        fn isAny(self: *Self, comptime name: []const u8) bool {
            for (self.opts.any_vars) |v| if (std.mem.eql(u8, v, name)) return true;
            return false;
        }

        fn anyCount(self: *Self) usize {
            var n: usize = 1;
            inline for (R.vars) |v| {
                if (self.isAny(v)) n *= domainLen(@TypeOf(@field(M, v)));
            }
            return n;
        }

        fn setAny(self: *Self, combo: usize) void {
            var rest = combo;
            inline for (R.vars) |v| {
                if (self.isAny(v)) {
                    const T = @TypeOf(@field(M, v));
                    const d = domainLen(T);
                    @field(M, v) = valueAt(T, rest % d);
                    rest /= d;
                }
            }
        }

        fn initialStates(self: *Self) !void {
            // Variables declared `= undefined` hold garbage until set.
            self.setAny(0);
            const base = self.buf(.base);
            save(base);
            self.cur_phase = .initial;
            for (0..self.anyCount()) |combo| {
                load(base);
                self.setAny(combo);
                if (@hasDecl(M, "init")) {
                    const F = @TypeOf(M.init);
                    const start = self.buf(.start);
                    save(start);
                    Watchdog.enter();
                    defer Watchdog.leave();
                    for (0..R.comboCount(F)) |c| {
                        load(start);
                        const args = R.argsFor(F, c);
                        const Ret = @typeInfo(F).@"fn".return_type.?;
                        if (@typeInfo(Ret) == .error_union) {
                            @call(.auto, M.init, args) catch continue;
                        } else {
                            @call(.auto, M.init, args);
                        }
                        self.generated += 1;
                        const next = self.buf(.next);
                        save(next);
                        _ = try self.add(next, null, no_parent, no_parent);
                    }
                } else {
                    self.generated += 1;
                    const next = self.buf(.next);
                    save(next);
                    _ = try self.add(next, null, no_parent, no_parent);
                }
            }
            self.cur_phase = .action;
        }

        pub fn run(self: *Self) !Outcome {
            active = self;
            panic_report = reportPanic;
            hang_report = reportHang;
            self.bufs = try self.gpa.alloc(i64, N * @typeInfo(Buf).@"enum".field_names.len);
            self.raw = try self.gpa.alloc(u8, raw_size * 2);
            self.setAny(0);
            save(self.buf(.snapshot));

            try self.initialStates();
            const initial = self.count;
            try self.header(initial);
            try self.out.flush();

            for (0..initial) |i| {
                const id: u32 = @intCast(i);
                load(self.stateAt(id, self.buf(.view)));
                const broken = self.checkNew(id);
                if (self.bad_rule) |name| return self.badRule(name);
                if (broken) |name| {
                    try self.out.print("Error: Invariant {s} is violated by the initial state:\n", .{name});
                    const n = try self.writeTrace(id);
                    try self.writeStats(0);
                    return self.finish(.{ .verdict = .invariant, .name = name, .trace_len = n });
                }
            }

            const want_graph = R.properties.len > 0;
            var head: usize = 0;
            while (head < self.count) : (head += 1) {
                const sid: u32 = @intCast(head);
                if (self.cut.items[sid]) continue;
                if (self.distinct() >= self.opts.max_states) {
                    try self.out.print("Stopped: reached --max-states ({d}) before the search finished.\n", .{self.opts.max_states});
                    try self.out.writeAll("The model may have an unbounded state. Cap it with a guard or a constraint.\n");
                    try self.writeStats(self.count - head);
                    return self.finish(.{ .verdict = .incomplete });
                }
                const cur = self.buf(.cur);
                const got = self.stateAt(sid, cur);
                if (got.ptr != cur.ptr) @memcpy(cur, got);
                const next = self.buf(.next);
                // Decode once; before each action, put the globals' bytes
                // back. An action that wrote nothing leaves the bytes as they
                // were, which is cheap to see even for a large state.
                load(cur);
                const raw = self.raw[0..raw_size];
                rawSave(raw);
                var moved = false;
                for (0..R.instance_count) |i| {
                    const inst: u32 = @intCast(i);
                    if (i > 0) rawLoad(raw);
                    self.cur_state = sid;
                    self.cur_inst = inst;
                    const err = callInstance(inst);
                    if (rawSame(raw)) continue;
                    save(next);
                    if (std.mem.eql(i64, next, cur)) continue;
                    moved = true;
                    self.fired[actionOf(inst)] = true;
                    self.generated += 1;
                    const added = try self.add(next, cur, sid, inst);
                    if (added.is_new) {
                        self.results.items[added.id] = try self.resultText(inst, err);
                        const broken = self.checkNew(added.id);
                        if (self.bad_rule) |name| return self.badRule(name);
                        if (broken) |name| {
                            try self.out.print("Error: Invariant {s} is violated.\n", .{name});
                            const n = try self.writeTrace(added.id);
                            try self.writeStats(self.count - head - 2);
                            return self.finish(.{ .verdict = .invariant, .name = name, .trace_len = n });
                        }
                    }
                    if (want_graph and !self.cut.items[added.id]) {
                        try self.edges.append(self.gpa, .{ .from = sid, .to = added.id, .inst = inst });
                    }
                }
                if (self.opts.deadlock and !moved) {
                    try self.out.writeAll("Error: Deadlock reached: no call changes this state.\n");
                    const n = try self.writeTrace(sid);
                    try self.writeStats(self.count - head - 1);
                    return self.finish(.{ .verdict = .deadlock, .trace_len = n });
                }
            }

            if (want_graph) {
                for (R.properties) |p| for ([_][]const u8{ p.p, p.q }) |name| {
                    if (name.len == 0) continue;
                    self.gpa.free(try self.evalAll(name));
                    if (self.bad_rule) |bad| return self.badRule(bad);
                };
                if (try self.checkProperties()) |o| return o;
            }

            try self.out.writeAll("Model checking completed. No error has been found.\n");
            try self.writeStats(0);
            if (self.opts.stats) inline for (R.actions, 0..) |name, i| if (!self.fired[i]) {
                switch (R.Payload(@TypeOf(@field(M, name)))) {
                    void => try self.out.print("Note: {s} never changed the state in this search. If it should, check its guard.\n", .{name}),
                    bool => try self.out.print("Note: {s} only reads, and a `false` from it is not reported. If it is a rule, write it without parameters, returning `bool`.\n", .{name}),
                    else => {},
                }
            };
            return self.finish(.{ .verdict = .pass });
        }

        // -- liveness ------------------------------------------------------------

        const Graph = struct {
            off: []u32,
            to: []u32,
            inst: []u32,
        };

        fn buildGraph(self: *Self) !Graph {
            const n = self.count;
            const off = try self.gpa.alloc(u32, n + 1);
            @memset(off, 0);
            for (self.edges.items) |e| off[e.from + 1] += 1;
            for (1..n + 1) |i| off[i] += off[i - 1];
            const to = try self.gpa.alloc(u32, self.edges.items.len);
            const inst = try self.gpa.alloc(u32, self.edges.items.len);
            const fill = try self.gpa.alloc(u32, n);
            defer self.gpa.free(fill);
            @memcpy(fill, off[0..n]);
            for (self.edges.items) |e| {
                to[fill[e.from]] = e.to;
                inst[fill[e.from]] = e.inst;
                fill[e.from] += 1;
            }
            return .{ .off = off, .to = to, .inst = inst };
        }

        fn freeGraph(self: *Self, g: Graph) void {
            self.gpa.free(g.off);
            self.gpa.free(g.to);
            self.gpa.free(g.inst);
        }

        fn evalAll(self: *Self, name: []const u8) ![]bool {
            const vals = try self.gpa.alloc(bool, self.count);
            self.cur_phase = .rule;
            self.cur_rule = name;
            for (0..self.count) |i| {
                self.cur_state = @intCast(i);
                load(self.stateAt(@intCast(i), self.buf(.view)));
                const before = self.raw[raw_size..];
                rawSave(before);
                Watchdog.enter();
                vals[i] = ruleByName(name);
                Watchdog.leave();
                if (!rawSame(before)) self.bad_rule = name;
            }
            self.cur_phase = .action;
            return vals;
        }

        const FairKind = enum(u8) { none, weak, strong };

        fn fairness(self: *Self) ![]FairKind {
            const kinds = try self.gpa.alloc(FairKind, R.instance_count);
            @memset(kinds, .none);
            inline for (R.actions, 0..) |name, ai| {
                const k: FairKind = if (contains(R.strong_fair, name)) .strong else if (contains(R.fair, name)) .weak else .none;
                for (R.instance_starts[ai]..R.instance_starts[ai + 1]) |i| kinds[i] = k;
            }
            return kinds;
        }

        /// Strongly connected components of the subgraph on `allowed`
        /// (iterative Tarjan). Returns the component id of each node,
        /// `no_parent` outside `allowed`.
        fn components(self: *Self, g: Graph, allowed: []const bool) !struct { comp: []u32, count: u32 } {
            const n = allowed.len;
            const index = try self.gpa.alloc(u32, n);
            defer self.gpa.free(index);
            const low = try self.gpa.alloc(u32, n);
            defer self.gpa.free(low);
            const on_stack = try self.gpa.alloc(bool, n);
            defer self.gpa.free(on_stack);
            const comp = try self.gpa.alloc(u32, n);
            @memset(index, no_parent);
            @memset(on_stack, false);
            @memset(comp, no_parent);
            var stack: std.ArrayList(u32) = .empty;
            defer stack.deinit(self.gpa);
            const Frame = struct { v: u32, e: u32 };
            var call: std.ArrayList(Frame) = .empty;
            defer call.deinit(self.gpa);
            var next_index: u32 = 0;
            var count: u32 = 0;

            for (0..n) |root_usize| {
                const root: u32 = @intCast(root_usize);
                if (!allowed[root] or index[root] != no_parent) continue;
                try call.append(self.gpa, .{ .v = root, .e = g.off[root] });
                index[root] = next_index;
                low[root] = next_index;
                next_index += 1;
                try stack.append(self.gpa, root);
                on_stack[root] = true;
                while (call.items.len > 0) {
                    const top = &call.items[call.items.len - 1];
                    const v = top.v;
                    if (top.e < g.off[v + 1]) {
                        const w = g.to[top.e];
                        top.e += 1;
                        if (!allowed[w]) continue;
                        if (index[w] == no_parent) {
                            index[w] = next_index;
                            low[w] = next_index;
                            next_index += 1;
                            try stack.append(self.gpa, w);
                            on_stack[w] = true;
                            try call.append(self.gpa, .{ .v = w, .e = g.off[w] });
                        } else if (on_stack[w]) {
                            low[v] = @min(low[v], index[w]);
                        }
                    } else {
                        _ = call.pop();
                        if (call.items.len > 0) {
                            const p = call.items[call.items.len - 1].v;
                            low[p] = @min(low[p], low[v]);
                        }
                        if (low[v] == index[v]) {
                            while (true) {
                                const w = stack.pop().?;
                                on_stack[w] = false;
                                comp[w] = count;
                                if (w == v) break;
                            }
                            count += 1;
                        }
                    }
                }
            }
            return .{ .comp = comp, .count = count };
        }

        /// Finds a set of states, all in `allowed`, that one fair behavior
        /// can loop through forever. With `need`, the loop must visit a
        /// state where `need` holds. Emerson-Lei for strong fairness.
        fn fairLoop(self: *Self, g: Graph, allowed: []const bool, kinds: []const FairKind, need: ?[]const bool) !?[]bool {
            const sc = try self.components(g, allowed);
            defer self.gpa.free(sc.comp);
            const n = allowed.len;
            const enabled = try self.gpa.alloc(u32, R.instance_count);
            defer self.gpa.free(enabled);
            const taken = try self.gpa.alloc(bool, R.instance_count);
            defer self.gpa.free(taken);

            // Nodes grouped by component.
            var members: std.ArrayList(std.ArrayList(u32)) = .empty;
            defer {
                for (members.items) |*m| m.deinit(self.gpa);
                members.deinit(self.gpa);
            }
            try members.resize(self.gpa, sc.count);
            for (members.items) |*m| m.* = .empty;
            for (0..n) |v| {
                if (sc.comp[v] != no_parent) try members.items[sc.comp[v]].append(self.gpa, @intCast(v));
            }

            var c: u32 = sc.count;
            while (c > 0) {
                c -= 1;
                const nodes = members.items[c].items;
                if (need) |nd| {
                    var any = false;
                    for (nodes) |v| any = any or nd[v];
                    if (!any) continue;
                }
                @memset(enabled, 0);
                @memset(taken, false);
                for (nodes) |v| {
                    for (g.off[v]..g.off[v + 1]) |e| {
                        enabled[g.inst[e]] += 1;
                        if (sc.comp[g.to[e]] == c) taken[g.inst[e]] = true;
                    }
                }
                var weak_ok = true;
                var strong_ok = true;
                for (0..R.instance_count) |a| {
                    if (taken[a]) continue;
                    switch (kinds[a]) {
                        .none => {},
                        .weak => if (enabled[a] == nodes.len) {
                            weak_ok = false;
                        },
                        .strong => if (enabled[a] > 0) {
                            strong_ok = false;
                        },
                    }
                }
                if (!weak_ok) continue;
                const mask = try self.gpa.alloc(bool, n);
                @memset(mask, false);
                for (nodes) |v| mask[v] = true;
                if (strong_ok) return mask;
                // Drop the states that enable a strongly fair action this
                // component never takes, and look again in what is left.
                for (nodes) |v| {
                    for (g.off[v]..g.off[v + 1]) |e| {
                        const a = g.inst[e];
                        if (kinds[a] == .strong and !taken[a]) mask[v] = false;
                    }
                }
                const sub = try self.fairLoop(g, mask, kinds, need);
                self.gpa.free(mask);
                if (sub) |m| return m;
            }
            return null;
        }

        /// Shortest path inside `region` from any state in `from` to any
        /// state in `to`. Returns the path of state ids.
        fn regionPath(self: *Self, g: Graph, region: []const bool, from: []const bool, to: []const bool) !?[]u32 {
            const n = region.len;
            const prev = try self.gpa.alloc(u32, n);
            defer self.gpa.free(prev);
            const seen = try self.gpa.alloc(bool, n);
            defer self.gpa.free(seen);
            @memset(seen, false);
            var queue: std.ArrayList(u32) = .empty;
            defer queue.deinit(self.gpa);
            for (0..n) |v| {
                if (from[v] and region[v]) {
                    seen[v] = true;
                    prev[v] = no_parent;
                    try queue.append(self.gpa, @intCast(v));
                }
            }
            var head: usize = 0;
            while (head < queue.items.len) : (head += 1) {
                const v = queue.items[head];
                if (to[v]) {
                    var path: std.ArrayList(u32) = .empty;
                    var cur = v;
                    while (cur != no_parent) : (cur = prev[cur]) try path.append(self.gpa, cur);
                    std.mem.reverse(u32, path.items);
                    return try path.toOwnedSlice(self.gpa);
                }
                for (g.off[v]..g.off[v + 1]) |e| {
                    const w = g.to[e];
                    if (region[w] and !seen[w]) {
                        seen[w] = true;
                        prev[w] = v;
                        try queue.append(self.gpa, w);
                    }
                }
            }
            return null;
        }

        fn appendPath(self: *Self, g: Graph, region: []const bool, from_id: u32, to_id: u32, seq: *std.ArrayList(u32)) !void {
            const n = region.len;
            const from = try self.gpa.alloc(bool, n);
            defer self.gpa.free(from);
            const to = try self.gpa.alloc(bool, n);
            defer self.gpa.free(to);
            @memset(from, false);
            @memset(to, false);
            from[from_id] = true;
            to[to_id] = true;
            const p = (try self.regionPath(g, region, from, to)).?;
            defer self.gpa.free(p);
            try seq.appendSlice(self.gpa, p[1..]);
        }

        fn edgeInst(g: Graph, from: u32, to: u32) u32 {
            for (g.off[from]..g.off[from + 1]) |e| if (g.to[e] == to) return g.inst[e];
            unreachable;
        }

        fn checkProperties(self: *Self) !?Outcome {
            const g = try self.buildGraph();
            defer self.freeGraph(g);
            const kinds = try self.fairness();
            defer self.gpa.free(kinds);
            const n = self.count;

            inline for (R.properties) |prop| {
                const p = try self.evalAll(prop.p);
                defer self.gpa.free(p);
                const q = if (prop.kind == .leads_to) try self.evalAll(prop.q) else try self.gpa.alloc(bool, 0);
                defer self.gpa.free(q);

                const region = try self.gpa.alloc(bool, n);
                defer self.gpa.free(region);
                const triggers = try self.gpa.alloc(bool, n);
                defer self.gpa.free(triggers);
                var need: ?[]const bool = null;
                var not_p: []bool = &.{};
                defer if (not_p.len > 0) self.gpa.free(not_p);

                for (0..n) |v| {
                    const live = !self.cut.items[v];
                    switch (prop.kind) {
                        .eventually => {
                            region[v] = live and !p[v];
                            triggers[v] = self.parent.items[v] == no_parent;
                        },
                        .always_eventually => {
                            region[v] = live and !p[v];
                            triggers[v] = true;
                        },
                        .eventually_always => {
                            region[v] = live;
                            triggers[v] = true;
                        },
                        .leads_to => {
                            region[v] = live and !q[v];
                            triggers[v] = p[v] and !q[v];
                        },
                    }
                }
                if (prop.kind == .eventually_always) {
                    not_p = try self.gpa.alloc(bool, n);
                    for (0..n) |v| not_p[v] = !p[v];
                    need = not_p;
                }
                // Keep only what a counterexample can reach from a trigger.
                const reach = try self.reachable(g, region, triggers);
                defer self.gpa.free(reach);

                if (try self.fairLoop(g, reach, kinds, need)) |loop| {
                    defer self.gpa.free(loop);
                    const label = switch (prop.kind) {
                        .eventually => "eventually",
                        .always_eventually => "always_eventually",
                        .eventually_always => "eventually_always",
                        .leads_to => "leads_to",
                    };
                    const name = if (prop.kind == .leads_to) prop.p ++ " ~> " ++ prop.q else prop.p;
                    try self.out.print("Error: Temporal property {s} ({s}) was violated.\n", .{ name, label });
                    const len = try self.writeLoop(g, reach, triggers, loop, kinds);
                    try self.writeStats(0);
                    return try self.finish(.{ .verdict = .property, .name = name, .trace_len = len });
                }
            }
            return null;
        }

        fn reachable(self: *Self, g: Graph, region: []const bool, from: []const bool) ![]bool {
            const n = region.len;
            const out = try self.gpa.alloc(bool, n);
            @memset(out, false);
            var queue: std.ArrayList(u32) = .empty;
            defer queue.deinit(self.gpa);
            for (0..n) |v| if (region[v] and from[v]) {
                out[v] = true;
                try queue.append(self.gpa, @intCast(v));
            };
            var head: usize = 0;
            while (head < queue.items.len) : (head += 1) {
                const v = queue.items[head];
                for (g.off[v]..g.off[v + 1]) |e| {
                    const w = g.to[e];
                    if (region[w] and !out[w]) {
                        out[w] = true;
                        try queue.append(self.gpa, w);
                    }
                }
            }
            return out;
        }

        fn writeLoop(self: *Self, g: Graph, region: []const bool, triggers: []const bool, loop: []const bool, kinds: []const FairKind) !usize {
            // Prefix: shortest path to a trigger, then inside the region to the loop.
            const inner = (try self.regionPath(g, region, triggers, loop)).?;
            defer self.gpa.free(inner);
            const head_path = try self.pathTo(inner[0]);
            defer self.gpa.free(head_path);

            var seq: std.ArrayList(u32) = .empty;
            defer seq.deinit(self.gpa);
            try seq.appendSlice(self.gpa, head_path);
            try seq.appendSlice(self.gpa, inner[1..]);
            const entry = seq.items[seq.items.len - 1];
            const entry_pos = seq.items.len;

            // The loop: visit every state of the component and take each
            // fair action the component can take, then return to the entry.
            var cur = entry;
            const n = loop.len;
            var targets: std.ArrayList([2]u32) = .empty;
            defer targets.deinit(self.gpa);
            for (0..n) |v| if (loop[v] and v != entry) try targets.append(self.gpa, .{ @intCast(v), no_parent });
            for (0..R.instance_count) |a| {
                if (kinds[a] == .none) continue;
                found: for (0..n) |v| {
                    if (!loop[v]) continue;
                    for (g.off[v]..g.off[v + 1]) |e| {
                        if (g.inst[e] == a and loop[g.to[e]]) {
                            try targets.append(self.gpa, .{ @intCast(v), g.to[e] });
                            break :found;
                        }
                    }
                }
            }
            var moved = false;
            for (targets.items) |t| {
                if (cur != t[0]) {
                    try self.appendPath(g, loop, cur, t[0], &seq);
                    cur = t[0];
                    moved = true;
                }
                if (t[1] != no_parent) {
                    try seq.append(self.gpa, t[1]);
                    cur = t[1];
                    moved = true;
                }
            }
            if (cur != entry) {
                try self.appendPath(g, loop, cur, entry, &seq);
                moved = true;
            }

            const w = self.out;
            try w.writeAll("Error: The following behavior constitutes a counter-example:\n");
            const states = seq.items;
            const last = if (moved) states.len - 1 else states.len;
            for (states[0..last], 0..) |sid, i| {
                if (i == 0) {
                    try w.print("State 1: <Initial predicate>\n", .{});
                } else {
                    try w.print("State {d}: <", .{i + 1});
                    try writeLabel(w, edgeInst(g, states[i - 1], sid));
                    try w.writeAll(">\n");
                }
                try self.writeState(self.stateAt(sid, self.buf(.view)));
            }
            if (moved) {
                try w.print("Back to state {d}: <", .{entry_pos});
                try writeLabel(w, edgeInst(g, states[states.len - 2], entry));
                try w.writeAll(">\n");
            } else {
                try w.print("State {d}: Stuttering\n", .{last + 1});
            }
            return last;
        }
    };
}

/// Checks a model and prints the report to `out`.
///
///     const outcome = try tla.check(@import("bank.zig"), gpa, out, .{});
///
/// The model's `pub var`s are restored to their starting values afterwards.
pub fn check(comptime M: type, gpa: Allocator, out: *Writer, opts: Options) !Outcome {
    var c = Checker(M).init(gpa, out, opts);
    defer c.deinit();
    return c.run();
}

/// Checks a model in a `test` block and fails the test on any violation.
/// The report goes to stderr.
pub fn expectPass(comptime M: type, opts: Options) !void {
    var buf: [4096]u8 = undefined;
    var w = std.Io.File.stderr().writer(std.Options.debug_io, &buf);
    const o = try check(M, std.testing.allocator, &w.interface, opts);
    if (o.verdict != .pass) return error.ModelCheckFailed;
}

/// Entry point for the driver that the `tla-zig` CLI generates.
pub fn main(comptime M: type, init: std.process.Init, any_vars: []const []const u8) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var opts: Options = .{ .any_vars = any_vars };
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--max-states") and i + 1 < args.len) {
            i += 1;
            opts.max_states = try std.fmt.parseInt(usize, args[i], 10);
        } else if (std.mem.eql(u8, a, "--name") and i + 1 < args.len) {
            i += 1;
            opts.model_name = args[i];
        } else if (std.mem.eql(u8, a, "--call-timeout") and i + 1 < args.len) {
            i += 1;
            const seconds = try std.fmt.parseInt(u32, args[i], 10);
            if (seconds > 0 and !@import("builtin").single_threaded) {
                Watchdog.on = true;
                (try std.Thread.spawn(.{}, Watchdog.watch, .{ init.io, seconds })).detach();
            }
        } else if (std.mem.eql(u8, a, "--deadlock")) {
            opts.deadlock = true;
        } else if (std.mem.eql(u8, a, "--machine")) {
            opts.machine = true;
        }
    }
    var buf: [64 * 1024]u8 = undefined;
    var w = std.Io.File.stdout().writer(init.io, &buf);
    const o = try check(M, init.gpa, &w.interface, opts);
    return switch (o.verdict) {
        .pass => 0,
        .incomplete => 2,
        .invalid => 3,
        else => 1,
    };
}
