//! Turns a model into a TLA+ module and a TLC config.
//!
//! Each function body is run symbolically: every `if`, `switch` and loop
//! exit splits the run into paths, and each path ends with a guard (the
//! conditions it took) and the new value of every state variable as a TLA+
//! expression of the old ones. An action is the disjunction of its paths.
//! Zig's safety checks (integer overflow, index out of bounds, `.?` on
//! null, `unreachable`, division by zero) become `Assert`s, so TLC reports
//! the same panics the native engine does.

const std = @import("std");
const Ast = std.zig.Ast;
const Allocator = std.mem.Allocator;
const model = @import("model.zig");
const Model = model.Model;
const Type = model.Type;
const Node = Ast.Node.Index;

pub const Error = error{ Unsupported, OutOfMemory };

pub const Diagnostic = struct {
    line: usize = 0,
    message: []const u8 = "",
};

pub const Output = struct {
    module_name: []const u8,
    tla: []const u8,
    cfg: []const u8,
    /// Actions that return `bool` and only read: they may be meant as rules.
    maybe_rules: []const usize = &.{},
};

/// A value: a TLA+ expression and its Zig type. `int`/`boolean` hold the
/// value when it is known while translating, so constant code folds away.
const Sym = struct {
    expr: []const u8,
    ty: Type,
    int: ?i128 = null,
    boolean: ?bool = null,
    /// Bounds of an integer, when they are tighter than its type's.
    bounds: ?Bounds = null,
    /// For a value made by `[old EXCEPT !sel = val]`: that update, so a
    /// later read of another field skips it instead of repeating `expr`.
    hist: ?*const Update = null,
};

const Bounds = struct { lo: i128, hi: i128 };

fn boundsOf(s: Sym) ?Bounds {
    if (s.int) |v| return .{ .lo = v, .hi = v };
    if (s.bounds) |b| return b;
    if (s.ty != .int) return null;
    const r = model.typeRange(s.ty.int);
    return .{ .lo = r.lo, .hi = r.hi };
}

/// What a comparison of values with these bounds always gives, if it does.
fn alwaysCompares(tag: Ast.Node.Tag, x: Bounds, y: Bounds) ?bool {
    // Contradicting conditions: this path is never taken.
    if (x.lo > x.hi or y.lo > y.hi) return null;
    const less = x.hi < y.lo;
    const greater = x.lo > y.hi;
    const equal = x.lo == x.hi and y.lo == y.hi and x.lo == y.lo;
    return switch (tag) {
        .equal_equal => if (equal) true else if (less or greater) false else null,
        .bang_equal => if (equal) false else if (less or greater) true else null,
        .less_than => if (less) true else if (x.lo >= y.hi) false else null,
        .greater_than => if (greater) true else if (x.hi <= y.lo) false else null,
        .less_or_equal => if (x.hi <= y.lo) true else if (greater) false else null,
        .greater_or_equal => if (x.lo >= y.hi) true else if (less) false else null,
        else => null,
    };
}

/// `(e + 3)` and `(e - 3)` as `e` and 3 or -3, so counting in a loop stays
/// short: `((n - 1) - 1)` is written `(n - 2)`.
const Offset = struct {
    base: []const u8,
    add: i128,

    fn of(e: []const u8) Offset {
        const whole: Offset = .{ .base = e, .add = 0 };
        if (e.len < 7 or e[0] != '(' or e[e.len - 1] != ')') return whole;
        const inner = e[1 .. e.len - 1];
        const sp = std.mem.lastIndexOfScalar(u8, inner, ' ') orelse return whole;
        if (sp < 3 or inner[sp - 2] != ' ') return whole;
        const n = std.fmt.parseInt(i128, inner[sp + 1 ..], 10) catch return whole;
        return switch (inner[sp - 1]) {
            '+' => .{ .base = inner[0 .. sp - 2], .add = n },
            '-' => .{ .base = inner[0 .. sp - 2], .add = -n },
            else => whole,
        };
    }
};

const Update = struct {
    old: Sym,
    sel: []const []const u8,
    val: Sym,
};

/// Whether selectors `a` and `b` (`.f` or `[i]`) surely name different
/// parts: different fields, or different constant indices.
fn disjoint(a: []const u8, b: []const u8) bool {
    if (a[0] == '.' and b[0] == '.') return !std.mem.eql(u8, a, b);
    if (a[0] == '[' and b[0] == '[') {
        const x = std.fmt.parseInt(i128, a[1 .. a.len - 1], 10) catch null;
        const y = std.fmt.parseInt(i128, b[1 .. b.len - 1], 10) catch null;
        if (x != null and y != null) return x.? != y.?;
        const m = Offset.of(a[1 .. a.len - 1]);
        const n = Offset.of(b[1 .. b.len - 1]);
        return std.mem.eql(u8, m.base, n.base) and m.add != n.add;
    }
    return false;
}

const Binding = struct {
    name: []const u8,
    val: Sym,
    mutable: bool,
    /// `const x = 3;`: Zig knows its value while compiling.
    is_comptime: bool = false,
    /// `const x = &place;`: `x` names that place.
    alias: ?Alias = null,
    /// `const s = xs[a..b];`: `s` names those elements.
    slice: ?Slice = null,
};

/// Where a pointer points: a state variable or local, then `[i]`/`.f`.
const Alias = struct {
    root: []const u8,
    is_state: ?usize,
    /// For a local: its index in `Path.locals`.
    local: usize = 0,
    sel: []const []const u8,
    ty: Type,
    /// False behind a `*const T` or a constant.
    writable: bool = true,
};

/// Elements `start` up to `start + len` of an array.
const Slice = struct {
    of: Elements,
    start: Sym,
    len: Sym,
    /// Where it ends in the array, when that is a known number.
    end: ?i128,
};

const Elements = union(enum) {
    /// Read and written where it is.
    place: Alias,
    /// An array nothing can change, such as a constant.
    value: Sym,

    fn array(e: Elements) Type.Array {
        return switch (e) {
            inline else => |x| x.ty.array,
        };
    }
};

const usize_type: Type = .{ .int = .{ .signed = false, .bits = 64 } };

const Defer = struct { node: Node, err_only: bool };

const Status = enum { running, returned, errored, panicked, broke, continued };

const Path = struct {
    conds: std.ArrayList([]const u8) = .empty,
    state: []Sym,
    locals: std.ArrayList(Binding) = .empty,
    defers: std.ArrayList(Defer) = .empty,
    status: Status = .running,
    ret: ?Sym = null,
    /// The error, when `status` is `errored`.
    err: ?Sym = null,
    /// The value of the branch just run, or of the `break` that is under
    /// way; see `Mode`.
    val: ?Sym = null,
    /// For `break :label` and `continue :label` under way.
    label: ?[]const u8 = null,
    /// Its conditions contradict each other, so it is never taken.
    impossible: bool = false,
    /// Where the locals of the function being run start in `locals`; the
    /// ones before are its callers', which only pointers reach.
    frame: usize = 0,

    fn clone(p: *const Path, a: Allocator) !Path {
        return .{
            .conds = try p.conds.clone(a),
            .state = try a.dupe(Sym, p.state),
            .locals = try p.locals.clone(a),
            .defers = try p.defers.clone(a),
            .status = p.status,
            .ret = p.ret,
            .err = p.err,
            .val = p.val,
            .label = p.label,
            .frame = p.frame,
            .impossible = p.impossible,
        };
    }
};

const Paths = std.ArrayList(Path);

/// The bounds of `s` on path `p`, given the conditions the path already
/// passed: after `n > 0`, `n == 0` can't hold. This ends loops such as
/// `while (pop()) |v|` where the code does.
fn learned(p: *const Path, s: Sym) ?Bounds {
    var b = boundsOf(s) orelse return null;
    if (s.int != null) return b;
    const of = Offset.of(s.expr);
    // Twice, since `n != 0` only helps once `n >= 0` is known.
    for (0..2) |_| for (p.conds.items) |c| {
        if (std.mem.startsWith(u8, c, "Assert(")) {
            const end = std.mem.lastIndexOf(u8, c, ", \"") orelse continue;
            // Its clauses, split at ` /\ ` outside parentheses.
            const all = c["Assert(".len..end];
            var depth: usize = 0;
            var from: usize = 0;
            for (all, 0..) |ch, i| switch (ch) {
                '(', '[', '{' => depth += 1,
                ')', ']', '}' => depth -|= 1,
                ' ' => if (depth == 0 and std.mem.startsWith(u8, all[i..], " /\\ ")) {
                    learn(&b, of, all[from..i], false);
                    from = i + 4;
                },
                else => {},
            };
            learn(&b, of, all[from..], false);
        } else if (std.mem.startsWith(u8, c, "~((") and std.mem.endsWith(u8, c, "))")) {
            learn(&b, of, c[3 .. c.len - 2], true);
        } else if (std.mem.startsWith(u8, c, "(") and std.mem.endsWith(u8, c, ")")) {
            learn(&b, of, c[1 .. c.len - 1], false);
        }
    };
    return b;
}

/// Tightens `b`, the bounds of `of`, by the condition `e op n` or `n <= e`,
/// or its negation. Any other condition teaches nothing.
fn learn(b: *Bounds, of: Offset, cond: []const u8, negated: bool) void {
    var e: []const u8 = undefined;
    var n: i128 = undefined;
    var op: []const u8 = undefined;
    if (std.mem.indexOf(u8, cond, " <= ")) |at| if (std.fmt.parseInt(i128, cond[0..at], 10)) |v| {
        n = v;
        e = cond[at + 4 ..];
        op = ">=";
    } else |_| {
        n = std.math.minInt(i128);
    } else n = std.math.minInt(i128);
    if (n == std.math.minInt(i128)) {
        const sp = std.mem.lastIndexOfScalar(u8, cond, ' ') orelse return;
        n = std.fmt.parseInt(i128, cond[sp + 1 ..], 10) catch return;
        const from = std.mem.lastIndexOfScalar(u8, cond[0..sp], ' ') orelse return;
        op = cond[from + 1 .. sp];
        e = cond[0..from];
    }
    const x = Offset.of(e);
    if (!std.mem.eql(u8, x.base, of.base)) return;
    // The same condition on `of`: both are the base plus a number.
    const v = n - x.add + of.add;
    const ops = [_]struct { []const u8, []const u8 }{ .{ "=", "#" }, .{ "#", "=" }, .{ "<", ">=" }, .{ ">=", "<" }, .{ ">", "<=" }, .{ "<=", ">" } };
    for (ops) |o| if (std.mem.eql(u8, op, o[0])) {
        const real = if (negated) o[1] else o[0];
        if (std.mem.eql(u8, real, "=")) b.* = .{ .lo = @max(b.lo, v), .hi = @min(b.hi, v) };
        if (std.mem.eql(u8, real, "#")) {
            if (b.lo == v) b.lo += 1;
            if (b.hi == v) b.hi -= 1;
        }
        if (std.mem.eql(u8, real, "<")) b.hi = @min(b.hi, v - 1);
        if (std.mem.eql(u8, real, ">=")) b.lo = @max(b.lo, v);
        if (std.mem.eql(u8, real, ">")) b.lo = @max(b.lo, v + 1);
        if (std.mem.eql(u8, real, "<=")) b.hi = @min(b.hi, v);
        return;
    };
}
const Checks = std.ArrayList([]const u8);

/// How deep to follow recursion that doesn't show where it ends, deepest
/// first: a function that calls itself twice doubles the text each time. A
/// call that goes deeper is reported, never left out.
const Attempt = struct {
    depth: u32,
    /// Try recursion as one expression before one path for each way
    /// through it. That is smaller for trees, larger for a chain of calls,
    /// and can't change state.
    fold: bool,
};
const attempts = [_]Attempt{
    .{ .depth = 40, .fold = false },
    .{ .depth = 16, .fold = false },
    .{ .depth = 12, .fold = true },
    .{ .depth = 8, .fold = true },
    .{ .depth = 8, .fold = false },
    .{ .depth = 5, .fold = true },
    .{ .depth = 5, .fold = false },
    .{ .depth = 4, .fold = false },
};
const max_memory = 1024 * 1024 * 1024;
/// With recursion there is another way to try, so give up sooner.
const max_memory_recursive = 160 * 1024 * 1024;
const max_loop_unroll = 64;
/// Branches in a loop double the paths each time round: give up before the
/// translation takes all the memory. The native engine doesn't need it.
const max_paths = 2048;
const max_text = 64 * 1024 * 1024;
const max_module = 8 * 1024 * 1024;
const tlc_int_max: i128 = std.math.maxInt(i32);
const tlc_int_min: i128 = -std.math.maxInt(i32);

const tla_reserved = [_][]const u8{
    "ASSUME",      "ASSUMPTION",    "AXIOM",  "CASE",     "CHOOSE",   "CONSTANT", "CONSTANTS", "DOMAIN",
    "ELSE",        "ENABLED",       "EXCEPT", "EXTENDS",  "IF",       "IN",       "INSTANCE",  "LET",
    "LOCAL",       "MODULE",        "OTHER",  "SUBSET",   "THEN",     "THEOREM",  "UNCHANGED", "UNION",
    "VARIABLE",    "VARIABLES",     "WITH",   "BOOLEAN",  "TRUE",     "FALSE",    "STRING",    "Nat",
    "Int",         "Print",         "PrintT", "Assert",   "JavaTime", "TLCGet",   "TLCSet",    "Permutations",
    "SortSeq",     "RandomElement", "Any",    "ToString", "TLCEval",  "Init",     "Next",      "Spec",
    "vars",        "NULL",          "Seq",    "Len",      "Append",   "Head",     "Tail",      "LEMMA",
    "PROPOSITION", "COROLLARY",     "PROOF",  "BY",       "OBVIOUS",  "OMITTED",  "QED",       "SF_",
    "WF_",         "Cardinality",   "Real",   "Infinity",
};

pub const Translator = struct {
    a: Allocator,
    m: *const Model,
    t: *const Ast,
    file: []const u8,
    diag: *Diagnostic,
    uses_null: bool = false,
    /// Parts of the expression being translated that already have a value.
    known: std.ArrayList(Known) = .empty,
    /// What a call to each function may do, itself or through others.
    effects: []Effects = &.{},
    /// How often each function is on the stack of calls being followed.
    active: []u32 = &.{},
    attempt: Attempt = attempts[0],
    /// Which attempt each function called by TLC (an action, a rule) is at,
    /// so one that needs a lot of text doesn't limit the others.
    choices: []const usize,
    /// The one being translated.
    root: ?usize = null,
    budget: *Budget,
    /// The text of the calls folded into expressions so far, for `LET`.
    folded: std.ArrayList([]const u8) = .empty,
    /// In an expression that can also be split into paths.
    can_split: bool = false,
    /// Set when the translation got too large, not when it met something
    /// it can't express.
    too_large: bool = false,
    /// Translating what a `return` returns, which may be an error.
    returning: bool = false,
    /// Finding a place to read from or point to, so a constant will do.
    reading: bool = false,
    /// The loops and labeled blocks around the code being translated.
    targets: std.ArrayList(BreakTarget) = .empty,
    depth: u32 = 0,
    ret_types: std.ArrayList(Type) = .empty,
    /// The struct whose method is being translated, so `Self` names it.
    this: ?usize = null,
    bound_count: u32 = 0,
    /// Bytes of TLA+ printed so far.
    printed: usize = 0,

    // -- helpers --------------------------------------------------------------

    fn fail(self: *Translator, node: Node, comptime fmt: []const u8, args: anytype) Error {
        self.diag.line = self.m.line(node);
        self.diag.message = try std.fmt.allocPrint(self.a, fmt, args);
        return error.Unsupported;
    }

    fn print(self: *Translator, comptime fmt: []const u8, args: anytype) ![]const u8 {
        const s = try std.fmt.allocPrint(self.a, fmt, args);
        self.printed += s.len;
        if (self.printed > max_text) {
            self.too_large = true;
            self.diag.message = "this code is too large to write out as TLA+";
            return error.Unsupported;
        }
        return s;
    }

    fn tok(self: *Translator, node: Node) []const u8 {
        return self.t.tokenSlice(self.t.nodeMainToken(node));
    }

    fn where(self: *Translator, node: Node) ![]const u8 {
        return self.print("{s}:{d}", .{ self.file, self.m.line(node) });
    }

    pub fn name(self: *Translator, n: []const u8) ![]const u8 {
        for (tla_reserved) |r| if (std.mem.eql(u8, r, n)) return self.print("{s}_z", .{n});
        if (n.len > 0 and n[0] == '_') return self.print("z{s}", .{n});
        return n;
    }

    /// A fresh name for a bound variable, so nested `[x \in S |-> e]`
    /// don't reuse one (TLA+ forbids shadowing).
    fn freshBound(self: *Translator) ![]const u8 {
        self.bound_count += 1;
        return self.print("zi_{d}", .{self.bound_count});
    }

    fn intLit(self: *Translator, v: i128) ![]const u8 {
        return if (v < 0) self.print("({d})", .{v}) else self.print("{d}", .{v});
    }

    fn boolSym(self: *Translator, b: bool) Sym {
        _ = self;
        return .{ .expr = if (b) "TRUE" else "FALSE", .ty = .bool, .boolean = b };
    }

    fn intSym(self: *Translator, v: i128, ty: Type) !Sym {
        return .{ .expr = try self.intLit(v), .ty = ty, .int = v };
    }

    fn quote(self: *Translator, s: []const u8) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try out.append(self.a, '"');
        for (s) |c| {
            if (c == '"' or c == '\\') try out.append(self.a, '\\');
            try out.append(self.a, c);
        }
        try out.append(self.a, '"');
        return out.items;
    }

    fn assertText(self: *Translator, cond: []const u8, msg: []const u8, node: Node) ![]const u8 {
        return self.print("Assert({s}, {s})", .{ cond, try self.quote(try self.print("{s} ({s})", .{ msg, try self.where(node) })) });
    }

    /// The text of a TLA+ set holding every value tla-zig tries for `ty`.
    pub fn domainText(self: *Translator, ty: Type) ![]const u8 {
        return switch (ty) {
            .bool => "BOOLEAN",
            .int => |i| blk: {
                const r = model.intRange(i);
                break :blk self.print("{s}..{s}", .{ try self.intLit(r.lo), try self.intLit(r.hi) });
            },
            .enum_type => |e| blk: {
                var out: std.ArrayList(u8) = .empty;
                try out.appendSlice(self.a, "{");
                for (self.m.enums[e].fields, 0..) |f, i| {
                    if (i > 0) try out.appendSlice(self.a, ", ");
                    try out.appendSlice(self.a, try self.quote(f));
                }
                try out.appendSlice(self.a, "}");
                break :blk out.items;
            },
            .optional => |o| blk: {
                self.uses_null = true;
                break :blk self.print("({s} \\cup {{NULL}})", .{try self.domainText(o.*)});
            },
            .array => |arr| self.print("[0..{d} -> {s}]", .{ arr.len -| 1, try self.domainText(arr.child.*) }),
            .struct_type => |x| blk: {
                const st = self.m.structs[x];
                if (st.tag != null) {
                    var sets: std.ArrayList([]const u8) = .empty;
                    for (st.fields) |f| {
                        if (f.ty == .void) {
                            try sets.append(self.a, try self.print("{{<<{s}>>}}", .{try self.quote(f.name)}));
                            continue;
                        }
                        const v = try self.freshBound();
                        try sets.append(self.a, try self.print("{{<<{s}, {s}>> : {s} \\in {s}}}", .{ try self.quote(f.name), v, v, try self.domainText(f.ty) }));
                    }
                    break :blk self.print("({s})", .{try std.mem.join(self.a, " \\cup ", sets.items)});
                }
                if (st.fields.len == 0) return error.Unsupported;
                var parts: std.ArrayList([]const u8) = .empty;
                for (st.fields) |f| try parts.append(self.a, try self.print("{s}: {s}", .{ try self.name(f.name), try self.domainText(f.ty) }));
                break :blk self.print("[{s}]", .{try std.mem.join(self.a, ", ", parts.items)});
            },
            else => error.Unsupported,
        };
    }

    // -- types ------------------------------------------------------------------

    fn peer(a: Type, b: Type) Type {
        if (a == .comptime_int) return b;
        if (b == .comptime_int) return a;
        if (a == .int and b == .int) {
            if (a.int.signed == b.int.signed) return if (a.int.bits >= b.int.bits) a else b;
            return if (a.int.signed) a else b;
        }
        if (a == .unknown) return b;
        return a;
    }

    /// `T` for `?T`: what a literal in its place is.
    fn inside(ty: Type) Type {
        return if (ty == .optional) ty.optional.* else ty;
    }

    /// The condition of `if (opt) |x|`.
    fn notNull(self: *Translator, opt: Sym, node: Node) !Sym {
        if (opt.ty != .optional) return self.fail(node, "a capture or `orelse` needs an optional", .{});
        self.uses_null = true;
        if (std.mem.eql(u8, opt.expr, "NULL")) return self.boolSym(false);
        if (opt.int != null) return self.boolSym(true);
        return .{ .expr = try self.print("({s} # NULL)", .{opt.expr}), .ty = .bool };
    }

    /// Wraps `s` in a range check for `ty`, as Zig's safety checks do.
    fn checkRange(self: *Translator, s: Sym, ty: Type, checks: *Checks, msg: []const u8, node: Node) !Sym {
        if (ty != .int) return s;
        const r = model.typeRange(ty.int);
        if (s.int) |v| {
            if (v < r.lo or v > r.hi) try checks.append(self.a, try self.assertText("FALSE", msg, node));
            return .{ .expr = s.expr, .ty = ty, .int = v };
        }
        // What is left of the bounds once the check has passed.
        const known_bounds = s.bounds orelse if (s.ty == .int) boundsOf(s).? else null;
        const after: ?Bounds = if (known_bounds) |b| .{ .lo = @max(b.lo, r.lo), .hi = @min(b.hi, r.hi) } else null;
        if (after) |b| if (b.lo > b.hi) {
            try checks.append(self.a, try self.assertText("FALSE", msg, node));
            return .{ .expr = s.expr, .ty = ty };
        };
        var parts: std.ArrayList([]const u8) = .empty;
        if (r.lo >= tlc_int_min) try parts.append(self.a, try self.print("{s} <= {s}", .{ try self.intLit(r.lo), s.expr }));
        if (r.hi <= tlc_int_max) try parts.append(self.a, try self.print("{s} <= {s}", .{ s.expr, try self.intLit(r.hi) }));
        if (parts.items.len > 0) {
            const cond = try std.mem.join(self.a, " /\\ ", parts.items);
            try checks.append(self.a, try self.assertText(cond, msg, node));
        }
        return .{ .expr = s.expr, .ty = ty, .bounds = after };
    }

    // -- lookup -------------------------------------------------------------------

    fn lookupLocal(p: *Path, n: []const u8) ?*Binding {
        return &p.locals.items[localIndex(p, n) orelse return null];
    }

    fn localIndex(p: *const Path, n: []const u8) ?usize {
        var i = p.locals.items.len;
        while (i > p.frame) {
            i -= 1;
            if (std.mem.eql(u8, p.locals.items[i].name, n)) return i;
        }
        return null;
    }

    fn constValue(self: *Translator, c: model.Const, node: Node) Error!Sym {
        var empty = Path{ .state = &.{} };
        var checks: Checks = .empty;
        const want: ?Type = if (c.ty) |tn| try self.typeOf(tn) else null;
        const s = try self.expr(&empty, c.node, want, &checks);
        if (checks.items.len > 0) return self.fail(node, "constant `{s}` must be a plain value", .{c.name});
        return s;
    }

    fn typeOf(self: *Translator, node: Node) Error!Type {
        var d: model.Diagnostic = .{};
        var r = TypeReader{ .tr = self, .diag = &d };
        return r.resolve(node);
    }

    // -- tagged unions --------------------------------------------------------------
    // `.{ .active = 2 }` is <<"active", 2>>, and `.idle` is <<"idle">>. TLC
    // compares tuples from the left, so it never compares two payloads of
    // different types.

    /// The tag of a union, as an index into `Model.enums`.
    fn unionTag(self: *Translator, ty: Type) ?usize {
        return if (ty == .struct_type) self.m.structs[ty.struct_type].tag else null;
    }

    fn tagOf(self: *Translator, u: Sym) Error!Sym {
        return self.select(u, "[1]", .{ .enum_type = self.unionTag(u.ty).? });
    }

    /// What Zig converts on its own: a tag to a union whose field has no
    /// payload, and a union to its tag.
    fn coerce(self: *Translator, s: Sym, want: ?Type) Error!Sym {
        const w = want orelse return s;
        const to = if (w == .optional and s.ty != .optional) w.optional.* else w;
        if (self.unionTag(to)) |e| if (s.ty == .enum_type and s.ty.enum_type == e)
            return .{ .expr = try self.print("<<{s}>>", .{s.expr}), .ty = to };
        if (to == .enum_type) if (self.unionTag(s.ty)) |e| if (e == to.enum_type) return self.tagOf(s);
        return s;
    }

    /// The union declared as `n`, also `Self` inside its methods.
    fn namedUnion(self: *Translator, n: []const u8) ?model.Struct {
        var i = self.m.findStruct(n);
        if (self.this) |x| for (self.m.structs[x].self_names) |sn| if (std.mem.eql(u8, sn, n)) {
            i = x;
        };
        const st = self.m.structs[i orelse return null];
        return if (st.tag != null) st else null;
    }

    /// `|x|` in a switch prong: a union's payload, or the value itself in an
    /// `else` prong and in a switch over anything else.
    fn captured(self: *Translator, whole: Sym, values: []const Node, node: Node) Error!Sym {
        if (self.unionTag(whole.ty) == null or values.len == 0) return whole;
        const st = self.m.structs[whole.ty.struct_type];
        const tag = self.t.tokenSlice(self.t.lastToken(values[0]));
        const f = st.field(tag) orelse return self.fail(node, "union `{s}` has no field `{s}`", .{ st.name, tag });
        if (f.ty == .void) return .{ .expr = "<void>", .ty = .void };
        return self.select(whole, "[2]", f.ty);
    }

    const BreakTarget = struct {
        label: ?[]const u8,
        is_loop: bool,
        /// The type `break v` gives a value of, when known.
        want: ?Type,
        /// Whether that value is what a `return` returns.
        returning: bool,
    };

    /// A part of the expression being translated that already has a value.
    /// `depth` tells it from the same code in another call of the function.
    const Known = struct { node: Node, val: Sym, depth: u32 };

    const Effects = struct {
        writes_state: bool = false,
        /// It can end up calling itself.
        recursive: bool = false,
        /// It is recursive, or calls something that is.
        uses_recursion: bool = false,
    };

    fn findEffects(self: *Translator) !void {
        const n = self.m.fns.len;
        self.effects = try self.a.alloc(Effects, n);
        self.active = try self.a.alloc(u32, n);
        @memset(self.active, 0);
        // calls[i * n + j]: function i calls function j, directly at first.
        const calls = try self.a.alloc(bool, n * n);
        @memset(calls, false);
        const t = self.t;
        for (self.m.fns, 0..) |f, i| {
            self.effects[i] = .{ .writes_state = self.writesState(f.body) };
            var k = t.firstToken(f.body);
            while (k <= t.lastToken(f.body)) : (k += 1) {
                if (t.tokenTag(k) != .identifier or t.tokenTag(k + 1) != .l_paren) continue;
                for (self.m.fns, 0..) |g, j| if (std.mem.eql(u8, g.name, t.tokenSlice(k))) {
                    calls[i * n + j] = true;
                };
            }
        }
        for (0..n) |via| for (0..n) |i| if (calls[i * n + via]) for (0..n) |j| {
            if (calls[via * n + j]) calls[i * n + j] = true;
        };
        const direct = try self.a.dupe(Effects, self.effects);
        for (self.effects, 0..) |*e, i| {
            e.recursive = calls[i * n + i];
            e.uses_recursion = for (0..n) |j| {
                if (calls[i * n + j] and calls[j * n + j]) break true;
            } else false;
            for (direct, 0..) |d, j| if (d.writes_state and calls[i * n + j]) {
                e.writes_state = true;
            };
        }
    }

    fn knownValue(self: *Translator, node: Node) ?Sym {
        var i = self.known.items.len;
        while (i > 0) {
            i -= 1;
            const k = self.known.items[i];
            if (k.node == node and k.depth == self.depth) return k.val;
        }
        return null;
    }

    // -- expressions ----------------------------------------------------------------

    fn expr(self: *Translator, p: *Path, node: Node, want: ?Type, checks: *Checks) Error!Sym {
        if (self.knownValue(node)) |v| return self.coerce(v, want);
        const v = try self.coerce(try self.exprAs(p, node, want, checks), want);
        // Asked before on this path: the answer is the same, so the other
        // way is not written out.
        if (v.ty == .bool and v.boolean == null) for (p.conds.items) |c| {
            if (std.mem.eql(u8, c, v.expr)) return self.boolSym(true);
            if (isNot(c, v.expr) or isNot(v.expr, c)) return self.boolSym(false);
        };
        return v;
    }

    /// `node`, where it only runs when `cond` is `holds`: calls in it learn
    /// from that, which is what ends most recursion.
    fn exprWhen(self: *Translator, p: *Path, cond: []const u8, holds: bool, node: Node, want: ?Type, checks: *Checks) Error!Sym {
        const n = p.conds.items.len;
        defer p.conds.shrinkRetainingCapacity(n);
        try p.conds.append(self.a, if (holds) cond else try self.print("~({s})", .{cond}));
        return self.expr(p, node, want, checks);
    }

    fn exprAs(self: *Translator, p: *Path, node: Node, want: ?Type, checks: *Checks) Error!Sym {
        const t = self.t;
        switch (t.nodeTag(node)) {
            .number_literal => {
                const text = self.tok(node);
                const v = std.fmt.parseInt(i128, text, 0) catch return self.fail(node, "unsupported number `{s}`", .{text});
                const ty: Type = if (want) |w| (if (w == .int) w else if (w == .optional and w.optional.* == .int) w.optional.* else .comptime_int) else .comptime_int;
                return self.intSym(v, ty);
            },
            .char_literal => return self.fail(node, "characters are not supported", .{}),
            .identifier => return self.identifier(p, node, want),
            .enum_literal => {
                const field = self.tok(node);
                var ty: Type = .unknown;
                if (want) |w| {
                    if (w == .enum_type) ty = w;
                    if (w == .optional and w.optional.* == .enum_type) ty = w.optional.*;
                    // `coerce` makes it a union.
                    if (self.unionTag(inside(w))) |e| ty = .{ .enum_type = e };
                }
                return .{ .expr = try self.quote(field), .ty = ty };
            },
            .grouped_expression => {
                const s = try self.expr(p, t.nodeData(node).node_and_token[0], want, checks);
                if (s.hist != null) return s;
                return .{ .expr = try self.print("({s})", .{s.expr}), .ty = s.ty, .int = s.int, .boolean = s.boolean };
            },
            .field_access => return self.fieldAccess(p, node, checks),
            .error_value => return .{ .expr = try self.quote(t.tokenSlice(t.lastToken(node))), .ty = .error_value },
            // The check fails first, so the value is never used.
            .unreachable_literal => {
                try checks.append(self.a, try self.assertText("FALSE", "reached unreachable code", node));
                return .{ .expr = if (want) |w| try self.someValue(w) else "FALSE", .ty = want orelse .unknown };
            },
            .deref => return self.pointee(p, t.nodeData(node).node, checks),
            .array_access => {
                const lhs_node, const idx_node = t.nodeData(node).node_and_node;
                if (try self.sliceOf(p, lhs_node, null, checks)) |sl| {
                    const idx = try self.expr(p, idx_node, usize_type, checks);
                    try self.indexCheck(idx, sl, checks, node);
                    return self.element(p, sl, idx, node);
                }
                const arr = try self.pointee(p, lhs_node, checks);
                if (arr.ty != .array) return self.fail(node, "only arrays can be indexed", .{});
                const idx = try self.expr(p, idx_node, .{ .int = .{ .signed = false, .bits = 64 } }, checks);
                try self.boundsCheck(idx, arr.ty.array.len, checks, node);
                return self.select(arr, try self.print("[{s}]", .{idx.expr}), arr.ty.array.child.*);
            },
            .unwrap_optional => {
                const inner = try self.expr(p, t.nodeData(node).node_and_token[0], null, checks);
                if (inner.ty != .optional) return self.fail(node, "`.?` needs an optional", .{});
                self.uses_null = true;
                try checks.append(self.a, try self.assertText(try self.print("{s} # NULL", .{inner.expr}), "attempt to use null value", node));
                return .{ .expr = inner.expr, .ty = inner.ty.optional.*, .hist = inner.hist };
            },
            .bool_not => {
                const s = try self.expr(p, t.nodeData(node).node, .bool, checks);
                if (s.boolean) |b| return self.boolSym(!b);
                return .{ .expr = try self.print("~({s})", .{s.expr}), .ty = .bool };
            },
            .negation, .negation_wrap => {
                const s = try self.expr(p, t.nodeData(node).node, want, checks);
                if (s.int) |v| return self.intSym(-v, s.ty);
                const r: Sym = .{ .expr = try self.print("(-{s})", .{s.expr}), .ty = s.ty };
                if (t.nodeTag(node) == .negation_wrap) return self.wrap(r, s.ty);
                return self.checkRange(r, s.ty, checks, "integer overflow", node);
            },
            .bool_and, .bool_or => {
                const lhs_node, const rhs_node = t.nodeData(node).node_and_node;
                const is_and = t.nodeTag(node) == .bool_and;
                const l = try self.expr(p, lhs_node, .bool, checks);
                if (l.boolean) |b| {
                    if (b != is_and) return self.boolSym(b);
                    return self.expr(p, rhs_node, .bool, checks);
                }
                var inner: Checks = .empty;
                const r = try self.exprWhen(p, l.expr, is_and, rhs_node, .bool, &inner);
                // The right side only runs when the left side lets it. An
                // `IF`, not `\/`: in an action TLC explores both sides of a
                // `\/`, so a check behind one would run regardless.
                for (inner.items) |c| try checks.append(self.a, if (is_and)
                    try self.print("(IF {s} THEN {s} ELSE TRUE)", .{ l.expr, c })
                else
                    try self.print("(IF {s} THEN TRUE ELSE {s})", .{ l.expr, c }));
                if (r.boolean) |b| {
                    if (b == is_and) return l;
                    return self.boolSym(b);
                }
                // In an action TLC explores both sides of `\/`, so it would
                // evaluate `v[p]` in `p >= 3 or v[p] == 0` even for p = 3. When
                // the right side can fail, an `IF` keeps Zig's short circuit.
                if (!is_and and (inner.items.len > 0 or mayFail(r.expr))) return .{ .expr = try self.print("(IF {s} THEN TRUE ELSE {s})", .{ l.expr, r.expr }), .ty = .bool };
                return .{ .expr = try self.print("({s} {s} {s})", .{ l.expr, if (is_and) "/\\" else "\\/", r.expr }), .ty = .bool };
            },
            .equal_equal, .bang_equal, .less_than, .greater_than, .less_or_equal, .greater_or_equal => return self.compare(p, node, checks),
            .add, .sub, .mul, .div, .mod, .add_wrap, .sub_wrap, .mul_wrap, .add_sat, .sub_sat, .mul_sat => return self.arith(p, node, want, checks),
            .@"orelse" => {
                const lhs_node, const rhs_node = t.nodeData(node).node_and_node;
                const l = try self.expr(p, lhs_node, null, checks);
                if (l.ty != .optional) return self.fail(node, "`orelse` needs an optional", .{});
                self.uses_null = true;
                var inner: Checks = .empty;
                const r = try self.exprWhen(p, try self.print("({s} # NULL)", .{l.expr}), false, rhs_node, l.ty.optional.*, &inner);
                if (r.ty == .error_value) return self.fail(node, "`orelse error.X` is translated where it is returned", .{});
                for (inner.items) |c| try checks.append(self.a, try self.print("(IF {s} # NULL THEN TRUE ELSE {s})", .{ l.expr, c }));
                return .{ .expr = try self.print("(IF {s} = NULL THEN {s} ELSE {s})", .{ l.expr, r.expr, l.expr }), .ty = if (r.ty == .optional) r.ty else l.ty.optional.* };
            },
            .if_simple, .@"if" => {
                const fi = t.fullIf(node).?;
                const else_node = fi.ast.else_expr.unwrap() orelse return self.fail(node, "an `if` expression needs an `else`", .{});
                var c1: Checks = .empty;
                var c2: Checks = .empty;
                const saved = p.locals.items.len;
                var c: Sym = undefined;
                if (fi.payload_token) |pt| {
                    if (fi.error_token != null) return self.fail(node, "`if` on an error union is not translated", .{});
                    if (t.tokenTag(pt) == .asterisk) return self.fail(node, "a `|*x|` capture is only translated in a statement", .{});
                    const opt = try self.expr(p, fi.ast.cond_expr, null, checks);
                    c = try self.notNull(opt, node);
                    try p.locals.append(self.a, .{ .name = t.tokenSlice(pt), .val = .{ .expr = opt.expr, .ty = opt.ty.optional.*, .hist = opt.hist }, .mutable = false });
                } else c = try self.expr(p, fi.ast.cond_expr, .bool, checks);
                const x = try self.exprWhen(p, c.expr, true, fi.ast.then_expr, want, &c1);
                p.locals.shrinkRetainingCapacity(saved);
                const y = try self.exprWhen(p, c.expr, false, else_node, want orelse x.ty, &c2);
                if ((x.ty == .error_value) != (y.ty == .error_value)) return self.fail(node, "an error in one branch only is translated where it is returned", .{});
                if (c.boolean) |b| {
                    try checks.appendSlice(self.a, if (b) c1.items else c2.items);
                    return if (b) x else y;
                }
                for (c1.items) |ck| try checks.append(self.a, try self.print("(IF {s} THEN {s} ELSE TRUE)", .{ c.expr, ck }));
                for (c2.items) |ck| try checks.append(self.a, try self.print("(IF {s} THEN TRUE ELSE {s})", .{ c.expr, ck }));
                return .{ .expr = try self.print("(IF {s} THEN {s} ELSE {s})", .{ c.expr, x.expr, y.expr }), .ty = if (x.ty == .comptime_int or x.ty == .unknown or y.ty == .optional) y.ty else x.ty };
            },
            .@"switch", .switch_comma => return self.switchExpr(p, node, want, checks),
            .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => return self.builtin(p, node, want, checks),
            .call_one, .call_one_comma, .call, .call_comma => return self.callExpr(p, node, checks),
            .array_init_one, .array_init_one_comma, .array_init_dot_two, .array_init_dot_two_comma, .array_init_dot, .array_init_dot_comma, .array_init, .array_init_comma => {
                var buf: [2]Node = undefined;
                const ai = t.fullArrayInit(&buf, node).?;
                var ty: ?Type = want;
                if (ai.ast.type_expr.unwrap()) |tn| {
                    const at = t.arrayType(tn);
                    const count = at.ast.elem_count;
                    if (t.nodeTag(count) == .identifier and std.mem.eql(u8, self.tok(count), "_")) {
                        // `[_]T{ ... }`: the length is the number of elements.
                        const child = try self.a.create(Type);
                        child.* = try self.typeOf(at.ast.elem_type);
                        ty = .{ .array = .{ .len = ai.ast.elements.len, .child = child } };
                    } else ty = try self.typeOf(tn);
                }
                const at = inside(ty orelse return self.fail(node, "tla-zig needs to know the array type here", .{}));
                if (at != .array) return self.fail(node, "expected an array", .{});
                if (ai.ast.elements.len != at.array.len) return self.fail(node, "array literal has the wrong length", .{});
                var parts: std.ArrayList([]const u8) = .empty;
                for (ai.ast.elements) |e| try parts.append(self.a, (try self.expr(p, e, at.array.child.*, checks)).expr);
                const zi = try self.freshBound();
                return .{ .expr = try self.print("[{s} \\in 0..{d} |-> <<{s}>>[{s} + 1]]", .{ zi, at.array.len -| 1, try std.mem.join(self.a, ", ", parts.items), zi }), .ty = at };
            },
            .struct_init_one, .struct_init_one_comma, .struct_init_dot_two, .struct_init_dot_two_comma, .struct_init_dot, .struct_init_dot_comma, .struct_init, .struct_init_comma => return self.structInit(p, node, want, checks),
            .@"try" => return self.fail(node, "`try` is only supported on a call in its own statement", .{}),
            else => return self.fail(node, "tla-zig can't translate `{s}` yet; check this file with --engine native", .{t.getNodeSource(node)}),
        }
    }

    fn identifier(self: *Translator, p: *Path, node: Node, want: ?Type) Error!Sym {
        const n = self.tok(node);
        if (std.mem.eql(u8, n, "true")) return self.boolSym(true);
        if (std.mem.eql(u8, n, "false")) return self.boolSym(false);
        if (std.mem.eql(u8, n, "null")) {
            self.uses_null = true;
            const ty: Type = if (want) |w| (if (w == .optional) w else .unknown) else .unknown;
            return .{ .expr = "NULL", .ty = ty };
        }
        if (std.mem.eql(u8, n, "undefined")) return self.fail(node, "`undefined` is only supported as a state variable's value", .{});
        if (lookupLocal(p, n)) |b| {
            if (b.alias != null) return self.fail(node, "`{s}` is a pointer; the translation can't compare, store or return one", .{n});
            if (b.slice != null) return self.fail(node, "`{s}` is a slice; the translation can't compare, store or return one", .{n});
            if (std.mem.eql(u8, b.val.expr, "<undefined>")) return self.fail(node, "`{s}` is read before it is given a value", .{n});
            return b.val;
        }
        if (self.m.findVar(n)) |i| {
            if (p.state.len == 0) return self.fail(node, "a constant can't read state", .{});
            return p.state[i];
        }
        if (self.m.findConst(n)) |c| return self.constValue(c, node);
        return self.fail(node, "unknown name `{s}`", .{n});
    }

    /// `base` followed by selector `sel` (`.f` or `[i]`), of type `ty`.
    /// Looks through the updates that made `base`: an update to another
    /// part is skipped, and an update to this part gives its value.
    fn select(self: *Translator, base: Sym, sel: []const u8, ty: Type) Error!Sym {
        var cur = base;
        while (cur.hist) |h| {
            if (std.mem.eql(u8, h.sel[0], sel)) {
                if (h.sel.len == 1) {
                    var v = h.val;
                    v.ty = ty;
                    return v;
                }
                // A deeper update inside this part.
                const inner = try self.select(h.old, sel, ty);
                return self.updated(inner, h.sel[1..], h.val);
            }
            if (!disjoint(h.sel[0], sel)) break;
            cur = h.old;
        }
        return .{ .expr = try self.print("{s}{s}", .{ try self.selectable(cur.expr), sel }), .ty = ty };
    }

    /// `[old EXCEPT !sel = val]`, remembering the update.
    fn updated(self: *Translator, old: Sym, sel: []const []const u8, val: Sym) Error!Sym {
        const u = try self.a.create(Update);
        u.* = .{ .old = old, .sel = sel, .val = val };
        return .{ .expr = try self.print("[{s} EXCEPT !{s} = {s}]", .{ old.expr, try std.mem.concat(self.a, u8, sel), val.expr }), .ty = old.ty, .hist = u };
    }

    /// The value of `node`, or what it points to when it is a pointer:
    /// `x` in `x.*`, `x.f`, `x[i]` and `x.method()`.
    fn pointee(self: *Translator, p: *Path, node_in: Node, checks: *Checks) Error!Sym {
        var node = node_in;
        while (self.t.nodeTag(node) == .grouped_expression) node = self.t.nodeData(node).node_and_token[0];
        if (self.t.nodeTag(node) == .identifier) if (lookupLocal(p, self.tok(node))) |b| if (b.alias) |al| return self.aliasValue(p, al);
        return self.expr(p, node_in, null, checks);
    }

    /// The place `node` names, to read it or to point to it.
    fn placeToRead(self: *Translator, p: *Path, node: Node, checks: *Checks) Error!Alias {
        const outer = self.reading;
        self.reading = true;
        defer self.reading = outer;
        return aliasOf(try self.place(p, node, checks));
    }

    fn aliasOf(pl: Place) Alias {
        return .{ .root = pl.root, .is_state = pl.is_state, .local = pl.local, .sel = pl.sel, .ty = pl.ty, .writable = pl.writable };
    }

    fn allOf(self: *Translator, of: Elements) !Slice {
        return .{ .of = of, .start = try self.intSym(0, usize_type), .len = try self.intSym(@intCast(of.array().len), usize_type), .end = @intCast(of.array().len) };
    }

    /// `node` as a slice: `xs[a..b]`, `&xs`, or a local that is a slice or a
    /// pointer to an array. `null` for anything else. `child` is the type
    /// of the elements, when known.
    fn sliceOf(self: *Translator, p: *Path, node: Node, child: ?Type, checks: *Checks) Error!?Slice {
        const t = self.t;
        switch (t.nodeTag(node)) {
            .grouped_expression => return self.sliceOf(p, t.nodeData(node).node_and_token[0], child, checks),
            .identifier => {
                const b = lookupLocal(p, self.tok(node)) orelse return null;
                if (b.slice) |sl| return sl;
                const al = b.alias orelse return null;
                return if (al.ty == .array) try self.allOf(.{ .place = al }) else null;
            },
            .address_of => return try self.allOf(try self.elementsOf(p, t.nodeData(node).node, child, checks)),
            else => {},
        }
        const full = t.fullSlice(node) orelse return null;
        if (full.ast.sentinel != .none) return self.fail(node, "sentinel-terminated slices are not translated", .{});
        const base = try self.sliceOf(p, full.ast.sliced, child, checks) orelse try self.allOf(try self.elementsOf(p, full.ast.sliced, child, checks));
        const start = try self.expr(p, full.ast.start, usize_type, checks);
        const end = if (full.ast.end.unwrap()) |e| try self.expr(p, e, usize_type, checks) else base.len;
        try self.sliceCheck(p, start, end, base.len, checks, node);
        var len = try self.arithOp(.sub, end, start, node, checks);
        // Its checks have passed, so it fits in the array.
        if (len.int == null) len.bounds = .{ .lo = 0, .hi = boundsOf(base.len).?.hi - (start.int orelse 0) };
        return .{ .of = base.of, .start = try self.sum(base.start, start, node), .len = len, .end = if (std.mem.eql(u8, end.expr, base.len.expr))
            base.end
        else if (base.start.int != null and end.int != null) base.start.int.? + end.int.? else null };
    }

    /// One path for each length `b.slice` can have. Code that uses a slice
    /// nearly always branches on its length anyway, and with a known length
    /// its indexes are numbers.
    fn splitLength(self: *Translator, p: Path, b: Binding, out: *std.ArrayList(Pointed)) !void {
        const max_lengths = 8;
        const len = if (b.slice) |sl| sl.len else return out.append(self.a, .{ .path = p, .b = b });
        const range = learned(&p, len);
        if (len.int != null or range == null or range.?.hi - range.?.lo >= max_lengths) return out.append(self.a, .{ .path = p, .b = b });
        var n = range.?.lo;
        while (n <= range.?.hi) : (n += 1) {
            var x: Pointed = .{ .path = try p.clone(self.a), .b = b };
            try x.path.conds.append(self.a, try self.print("({s} = {d})", .{ len.expr, n }));
            const sl = &x.b.slice.?;
            sl.len = try self.intSym(n, usize_type);
            if (sl.end) |e| sl.start = try self.intSym(e - n, usize_type);
            try out.append(self.a, x);
        }
    }

    const Pointed = struct { path: Path, b: Binding };

    /// `a + b`, for a sum that is known to fit.
    fn sum(self: *Translator, a: Sym, b: Sym, node: Node) !Sym {
        if (a.int == 0) return b;
        if (b.int == 0) return a;
        var fits: Checks = .empty;
        return if (a.int != null) self.arithOp(.add, b, a, node, &fits) else self.arithOp(.add, a, b, node, &fits);
    }

    fn indexCheck(self: *Translator, idx: Sym, sl: Slice, checks: *Checks, node: Node) !void {
        if (sl.len.int) |n| return self.boundsCheck(idx, @intCast(@max(n, 0)), checks, node);
        // The second half follows from the first, and ends loops.
        try checks.append(self.a, try self.assertText(try self.print("0 <= {s} /\\ {s} < {s} /\\ {s} < {d}", .{ idx.expr, idx.expr, sl.len.expr, idx.expr, boundsOf(sl.len).?.hi }), "index out of bounds", node));
    }

    fn elementAlias(self: *Translator, of: Alias, sl: Slice, idx: Sym, node: Node) !Alias {
        var al = of;
        const sel = try self.print("[{s}]", .{(try self.sum(sl.start, idx, node)).expr});
        al.sel = try std.mem.concat(self.a, []const u8, &.{ of.sel, &.{sel} });
        al.ty = of.ty.array.child.*;
        return al;
    }

    /// The value of `sl[idx]`.
    fn element(self: *Translator, p: *Path, sl: Slice, idx: Sym, node: Node) Error!Sym {
        return switch (sl.of) {
            .place => |of| self.aliasValue(p, try self.elementAlias(of, sl, idx, node)),
            .value => |v| self.select(v, try self.print("[{s}]", .{(try self.sum(sl.start, idx, node)).expr}), v.ty.array.child.*),
        };
    }

    /// The current value at the place a pointer points to.
    fn aliasValue(self: *Translator, p: *Path, al: Alias) !Sym {
        var v = if (al.is_state) |i| p.state[i] else p.locals.items[al.local].val;
        for (al.sel, 0..) |sel, k| v = try self.select(v, sel, if (k == al.sel.len - 1) al.ty else .unknown);
        v.ty = al.ty; // `|*x|` on an optional: the same place, not optional
        return v;
    }

    fn fieldAccess(self: *Translator, p: *Path, node: Node, checks: *Checks) Error!Sym {
        const t = self.t;
        const lhs_node, const field_tok = t.nodeData(node).node_and_token;
        const field = t.tokenSlice(field_tok);
        if (t.nodeTag(lhs_node) == .identifier) {
            if (self.m.findEnum(self.tok(lhs_node))) |e| {
                for (self.m.enums[e].fields) |f| if (std.mem.eql(u8, f, field)) return .{ .expr = try self.quote(f), .ty = .{ .enum_type = e } };
                return self.fail(node, "enum `{s}` has no field `{s}`", .{ self.m.enums[e].name, field });
            }
            // `U.idle` is the tag, which converts to a `U`.
            if (self.namedUnion(self.tok(lhs_node))) |u| {
                if (u.field(field) == null) return self.fail(node, "union `{s}` has no field `{s}`", .{ u.name, field });
                return .{ .expr = try self.quote(field), .ty = .{ .enum_type = u.tag.? } };
            }
        }
        if (std.mem.eql(u8, field, "len")) if (try self.sliceOf(p, lhs_node, null, checks)) |sl| return sl.len;
        const lhs = try self.pointee(p, lhs_node, checks);
        if (lhs.ty == .array and std.mem.eql(u8, field, "len")) return self.intSym(@intCast(lhs.ty.array.len), .{ .int = .{ .signed = false, .bits = 64 } });
        if (lhs.ty == .struct_type) {
            const st = self.m.structs[lhs.ty.struct_type];
            const f = st.field(field) orelse return self.fail(node, "struct `{s}` has no field `{s}`", .{ st.name, field });
            if (st.tag != null) {
                try self.activeCheck(lhs, field, checks, node);
                if (f.ty == .void) return self.fail(node, "`{s}` has no value", .{t.getNodeSource(node)});
                return self.select(lhs, "[2]", f.ty);
            }
            return self.select(lhs, try self.print(".{s}", .{try self.name(field)}), f.ty);
        }
        return self.fail(node, "tla-zig can't translate `{s}`", .{t.getNodeSource(node)});
    }

    fn activeCheck(self: *Translator, u: Sym, field: []const u8, checks: *Checks, node: Node) !void {
        const cond = try self.print("{s} = {s}", .{ (try self.tagOf(u)).expr, try self.quote(field) });
        try checks.append(self.a, try self.assertText(cond, try self.print("access of union field '{s}' while another field is active", .{field}), node));
    }

    /// `e`, in parentheses unless it is a name followed by `[i]` and `.f`
    /// selectors, so `.f` or `[i]` can follow it.
    fn selectable(self: *Translator, e: []const u8) ![]const u8 {
        var depth: usize = 0;
        for (e, 0..) |c, i| switch (c) {
            '[' => depth += 1,
            ']' => depth -|= 1,
            '(' => if (depth == 0 or i == 0) return self.print("({s})", .{e}),
            ' ' => if (depth == 0) return self.print("({s})", .{e}),
            else => {},
        };
        if (e.len > 0 and e[0] == '[') return self.print("({s})", .{e});
        return e;
    }

    /// One fixed value of `ty`, for a field left `undefined`.
    fn someValue(self: *Translator, ty: Type) Error![]const u8 {
        return switch (ty) {
            .bool => "FALSE",
            .int => |i| self.intLit(@max(model.typeRange(i).lo, @min(0, model.typeRange(i).hi))),
            .enum_type => |e| self.quote(self.m.enums[e].fields[0]),
            .optional => blk: {
                self.uses_null = true;
                break :blk "NULL";
            },
            .array => |arr| self.print("[{s} \\in 0..{d} |-> {s}]", .{ try self.freshBound(), arr.len -| 1, try self.someValue(arr.child.*) }),
            .struct_type => |x| blk: {
                if (self.m.structs[x].tag != null) {
                    const f = self.m.structs[x].fields[0];
                    if (f.ty == .void) break :blk self.print("<<{s}>>", .{try self.quote(f.name)});
                    break :blk self.print("<<{s}, {s}>>", .{ try self.quote(f.name), try self.someValue(f.ty) });
                }
                var parts: std.ArrayList([]const u8) = .empty;
                for (self.m.structs[x].fields) |f| try parts.append(self.a, try self.print("{s} |-> {s}", .{ try self.name(f.name), try self.someValue(f.ty) }));
                break :blk self.print("[{s}]", .{try std.mem.join(self.a, ", ", parts.items)});
            },
            else => error.Unsupported,
        };
    }

    /// A struct literal, `.{ .a = 1 }` or `T{ .a = 1 }`, as a TLA+ record.
    /// Fields it leaves out take their default values.
    fn structInit(self: *Translator, p: *Path, node: Node, want: ?Type, checks: *Checks) Error!Sym {
        const t = self.t;
        var buf: [2]Node = undefined;
        const si = t.fullStructInit(&buf, node).?;
        var ty: ?Type = want;
        if (si.ast.type_expr.unwrap()) |tn| ty = try self.typeOf(tn);
        const st_ty = inside(ty orelse return self.fail(node, "tla-zig needs to know the struct type here", .{}));
        if (st_ty == .array and si.ast.fields.len == 0 and st_ty.array.len == 0) return .{ .expr = "<<>>", .ty = st_ty };
        if (st_ty != .struct_type) return self.fail(node, "expected a struct", .{});
        const st = self.m.structs[st_ty.struct_type];
        for (si.ast.fields) |fnode| {
            const fname = t.tokenSlice(t.firstToken(fnode) - 2);
            if (st.field(fname) == null) return self.fail(fnode, "struct `{s}` has no field `{s}`", .{ st.name, fname });
        }
        if (st.tag != null) {
            if (si.ast.fields.len != 1) return self.fail(node, "a union literal sets one field", .{});
            const vn = si.ast.fields[0];
            const f = st.field(t.tokenSlice(t.firstToken(vn) - 2)).?;
            if (f.ty == .void) return .{ .expr = try self.print("<<{s}>>", .{try self.quote(f.name)}), .ty = st_ty };
            const undef = t.nodeTag(vn) == .identifier and std.mem.eql(u8, self.tok(vn), "undefined");
            const v = if (undef) try self.someValue(f.ty) else (try self.expr(p, vn, f.ty, checks)).expr;
            return .{ .expr = try self.print("<<{s}, {s}>>", .{ try self.quote(f.name), v }), .ty = st_ty };
        }
        var parts: std.ArrayList([]const u8) = .empty;
        for (st.fields) |f| {
            var value: ?Node = null;
            for (si.ast.fields) |fnode| {
                if (std.mem.eql(u8, t.tokenSlice(t.firstToken(fnode) - 2), f.name)) value = fnode;
            }
            const from = value orelse f.default;
            const v: Sym = if (from) |vn| blk: {
                // Reading it first is undefined behavior in Zig; correct
                // code writes it first, so any value of the type will do.
                if (t.nodeTag(vn) == .identifier and std.mem.eql(u8, self.tok(vn), "undefined"))
                    break :blk .{ .expr = try self.someValue(f.ty), .ty = f.ty };
                if (value != null) break :blk try self.expr(p, vn, f.ty, checks);
                var empty = Path{ .state = &.{} };
                break :blk try self.expr(&empty, vn, f.ty, checks);
            } else return self.fail(node, "missing field `{s}` of struct `{s}`", .{ f.name, st.name });
            try parts.append(self.a, try self.print("{s} |-> {s}", .{ try self.name(f.name), v.expr }));
        }
        if (parts.items.len == 0) return self.fail(node, "empty structs are not translated", .{});
        return .{ .expr = try self.print("[{s}]", .{try std.mem.join(self.a, ", ", parts.items)}), .ty = st_ty };
    }

    fn boundsCheck(self: *Translator, idx: Sym, len: usize, checks: *Checks, node: Node) !void {
        if (idx.int) |v| {
            if (v < 0 or v >= len) try checks.append(self.a, try self.assertText("FALSE", "index out of bounds", node));
            return;
        }
        try checks.append(self.a, try self.assertText(try self.print("0 <= {s} /\\ {s} < {d}", .{ idx.expr, idx.expr, len }), "index out of bounds", node));
    }

    fn compare(self: *Translator, p: *Path, node: Node, checks: *Checks) Error!Sym {
        const t = self.t;
        const lhs_node, const rhs_node = t.nodeData(node).node_and_node;
        // Evaluate the side with a type first, so `.red` and `null` get one.
        var l: Sym = undefined;
        var r: Sym = undefined;
        const lhs_untyped = switch (t.nodeTag(lhs_node)) {
            .enum_literal => true,
            .identifier => std.mem.eql(u8, self.tok(lhs_node), "null"),
            else => false,
        };
        if (lhs_untyped) {
            r = try self.expr(p, rhs_node, null, checks);
            if (self.unionTag(r.ty) != null) r = try self.tagOf(r);
            l = try self.expr(p, lhs_node, r.ty, checks);
        } else {
            l = try self.expr(p, lhs_node, null, checks);
            if (self.unionTag(l.ty) != null) l = try self.tagOf(l);
            r = try self.expr(p, rhs_node, l.ty, checks);
        }
        if (l.ty == .array or r.ty == .array) return self.fail(node, "compare arrays with std.mem.eql in the native engine; the translation can't", .{});
        if (l.ty == .struct_type or r.ty == .struct_type) return self.fail(node, "structs can't be compared with `==`", .{});
        const op: []const u8 = switch (t.nodeTag(node)) {
            .equal_equal => "=",
            .bang_equal => "#",
            .less_than => "<",
            .greater_than => ">",
            .less_or_equal => "<=",
            .greater_or_equal => ">=",
            else => unreachable,
        };
        if (l.int != null and r.int != null) {
            const x = l.int.?;
            const y = r.int.?;
            return self.boolSym(switch (t.nodeTag(node)) {
                .equal_equal => x == y,
                .bang_equal => x != y,
                .less_than => x < y,
                .greater_than => x > y,
                .less_or_equal => x <= y,
                .greater_or_equal => x >= y,
                else => unreachable,
            });
        }
        if (l.ty.isInt() and r.ty.isInt()) if (learned(p, l)) |x| if (learned(p, r)) |y| {
            if (x.lo > x.hi or y.lo > y.hi) p.impossible = true;
            if (alwaysCompares(t.nodeTag(node), x, y)) |b| return self.boolSym(b);
        };
        if (isTag(l.expr) and isTag(r.expr)) {
            const eq = std.mem.eql(u8, l.expr, r.expr);
            if (t.nodeTag(node) == .equal_equal) return self.boolSym(eq);
            if (t.nodeTag(node) == .bang_equal) return self.boolSym(!eq);
        }
        if (l.boolean != null and r.boolean != null) {
            const eq = l.boolean.? == r.boolean.?;
            if (t.nodeTag(node) == .equal_equal) return self.boolSym(eq);
            if (t.nodeTag(node) == .bang_equal) return self.boolSym(!eq);
        }
        return .{ .expr = try self.print("({s} {s} {s})", .{ l.expr, op, r.expr }), .ty = .bool };
    }

    /// Zig gives `@min` and `@max` the smallest type their result fits:
    /// `@min(x, 1)` is a `u1`, so `@min(x, 1) +| 1` is at most 1.
    fn minMaxType(self: *Translator, p: *const Path, is_min: bool, nodes: [2]Node, vals: [2]Sym) Type {
        const x = vals[0];
        const y = vals[1];
        const ty = peer(x.ty, y.ty);
        if (ty != .int) return ty;
        var b: [2]Bounds = undefined;
        for (&b, nodes, vals) |*to, node, v| {
            const known = if (v.int != null and self.isComptime(p, node)) v.int else null;
            const r = if (known == null and v.ty == .int) model.typeRange(v.ty.int) else null;
            to.* = if (r) |x_| .{ .lo = x_.lo, .hi = x_.hi } else .{ .lo = known orelse return ty, .hi = known orelse return ty };
        }
        const lo = if (is_min) @min(b[0].lo, b[1].lo) else @max(b[0].lo, b[1].lo);
        const hi = if (is_min) @min(b[0].hi, b[1].hi) else @max(b[0].hi, b[1].hi);
        var bits: u16 = 0;
        while (true) : (bits += 1) {
            const i: Type.Int = .{ .signed = lo < 0, .bits = bits };
            if (lo < 0 and bits == 0) continue;
            const r = model.typeRange(i);
            if (r.lo <= lo and hi <= r.hi) return .{ .int = i };
        }
    }

    /// Whether Zig knows the value of `node` while compiling.
    fn isComptime(self: *Translator, p: *const Path, node: Node) bool {
        const t = self.t;
        return switch (t.nodeTag(node)) {
            .number_literal => true,
            .negation => self.isComptime(p, t.nodeData(node).node),
            .grouped_expression => self.isComptime(p, t.nodeData(node).node_and_token[0]),
            .add, .sub, .mul, .div, .mod => self.isComptime(p, t.nodeData(node).node_and_node[0]) and self.isComptime(p, t.nodeData(node).node_and_node[1]),
            .identifier => if (localIndex(p, self.tok(node))) |i| p.locals.items[i].is_comptime else self.m.findConst(self.tok(node)) != null,
            .field_access => b: { // `xs.len` of an array
                const of, const field = t.nodeData(node).node_and_token;
                if (!std.mem.eql(u8, t.tokenSlice(field), "len") or t.nodeTag(of) != .identifier) break :b false;
                const n = self.tok(of);
                if (localIndex(p, n)) |i| {
                    const l = p.locals.items[i];
                    break :b l.alias == null and l.slice == null and l.val.ty == .array;
                }
                break :b if (self.m.findVar(n)) |i| self.m.vars[i].ty == .array else self.m.findConst(n) != null;
            },
            .builtin_call_two, .builtin_call_two_comma => std.mem.eql(u8, self.tok(node), "@as") and self.isComptime(p, t.nodeData(node).opt_node_and_opt_node[1].unwrap().?),
            else => false,
        };
    }

    fn wrap(self: *Translator, s: Sym, ty: Type) !Sym {
        if (ty != .int) return s;
        const r = model.typeRange(ty.int);
        if (r.hi > tlc_int_max or r.lo < tlc_int_min) return error.Unsupported;
        const span = r.hi - r.lo + 1;
        if (s.int) |v| return self.intSym(@mod(v - r.lo, span) + r.lo, ty);
        return .{ .expr = try self.print("(((({s}) - {s}) % {d}) + {s})", .{ s.expr, try self.intLit(r.lo), span, try self.intLit(r.lo) }), .ty = ty };
    }

    fn arith(self: *Translator, p: *Path, node: Node, want: ?Type, checks: *Checks) Error!Sym {
        const t = self.t;
        const lhs_node, const rhs_node = t.nodeData(node).node_and_node;
        const l = try self.expr(p, lhs_node, want, checks);
        const r = try self.expr(p, rhs_node, if (l.ty == .comptime_int) want else l.ty, checks);
        return self.arithOp(t.nodeTag(node), l, r, node, checks);
    }

    fn arithOp(self: *Translator, tag: Ast.Node.Tag, l: Sym, r: Sym, node: Node, checks: *Checks) Error!Sym {
        if (!l.ty.isInt() or !r.ty.isInt()) {
            if (l.ty != .unknown and r.ty != .unknown) return self.fail(node, "arithmetic needs integers", .{});
        }
        const ty = peer(l.ty, r.ty);
        if (tag == .div or tag == .mod) {
            if (ty == .int and ty.int.signed and (l.int == null or r.int == null))
                return self.fail(node, "signed `/` and `%` don't compile in Zig; use @divTrunc, @divFloor, @mod or @rem", .{});
            try self.nonZero(r, checks, node);
        }
        if (l.int != null and r.int != null) {
            const x = l.int.?;
            const y = r.int.?;
            const v: i128 = switch (tag) {
                .add, .add_wrap, .add_sat => x + y,
                .sub, .sub_wrap, .sub_sat => x - y,
                .mul, .mul_wrap, .mul_sat => x * y,
                .div => if (y == 0) 0 else @divTrunc(x, y),
                .mod => if (y == 0) 0 else @mod(x, y),
                else => unreachable,
            };
            const s = try self.intSym(v, ty);
            return switch (tag) {
                .add_wrap, .sub_wrap, .mul_wrap => self.wrap(s, ty),
                .add_sat, .sub_sat, .mul_sat => self.saturate(s, ty),
                else => self.checkRange(s, ty, checks, "integer overflow", node),
            };
        }
        const op: []const u8 = switch (tag) {
            .add, .add_wrap, .add_sat => "+",
            .sub, .sub_wrap, .sub_sat => "-",
            .mul, .mul_wrap, .mul_sat => "*",
            .div => "\\div",
            .mod => "%",
            else => unreachable,
        };
        var s: Sym = .{ .expr = undefined, .ty = ty };
        if (r.int != null and (tag == .add or tag == .sub)) {
            const from = Offset.of(l.expr);
            const n = from.add + if (tag == .add) r.int.? else -r.int.?;
            s.expr = if (n == 0) from.base else try self.print("({s} {s} {d})", .{ from.base, if (n < 0) "-" else "+", @abs(n) });
        } else s.expr = try self.print("({s} {s} {s})", .{ l.expr, op, r.expr });
        // Without bounds here, the result could be taken to fit its type.
        s.bounds = .{ .lo = std.math.minInt(i128), .hi = std.math.maxInt(i128) };
        if (boundsOf(l)) |x| if (boundsOf(r)) |y| switch (tag) {
            .add => s.bounds = .{ .lo = x.lo +| y.lo, .hi = x.hi +| y.hi },
            .sub => s.bounds = .{ .lo = x.lo -| y.hi, .hi = x.hi -| y.lo },
            else => {},
        };
        return switch (tag) {
            .add_wrap, .sub_wrap, .mul_wrap => self.wrap(s, ty) catch self.fail(node, "wrapping arithmetic on types wider than 31 bits is not translated", .{}),
            .add_sat, .sub_sat, .mul_sat => self.saturate(s, ty),
            else => self.checkRange(s, ty, checks, "integer overflow", node),
        };
    }

    fn saturate(self: *Translator, s: Sym, ty: Type) !Sym {
        if (ty != .int) return s;
        const r = model.typeRange(ty.int);
        if (s.int) |v| return self.intSym(std.math.clamp(v, r.lo, r.hi), ty);
        // Named once when it is long: else sums of sums triple each time.
        const let: ?[]const u8 = if (s.expr.len > 200) try self.freshBound() else null;
        var e = let orelse s.expr;
        if (r.hi <= tlc_int_max) e = try self.print("(IF {s} > {s} THEN {s} ELSE {s})", .{ e, try self.intLit(r.hi), try self.intLit(r.hi), e });
        if (r.lo >= tlc_int_min) e = try self.print("(IF {s} < {s} THEN {s} ELSE {s})", .{ e, try self.intLit(r.lo), try self.intLit(r.lo), e });
        if (let) |n| e = try self.print("(LET {s} == {s} IN {s})", .{ n, s.expr, e });
        return .{ .expr = e, .ty = ty };
    }

    fn nonZero(self: *Translator, r: Sym, checks: *Checks, node: Node) !void {
        if (r.int) |v| {
            if (v == 0) try checks.append(self.a, try self.assertText("FALSE", "division by zero", node));
            return;
        }
        try checks.append(self.a, try self.assertText(try self.print("{s} # 0", .{r.expr}), "division by zero", node));
    }

    fn builtinArgs(self: *Translator, node: Node, buf: *[2]Node) []const Node {
        return self.t.builtinCallParams(buf, node).?;
    }

    fn builtin(self: *Translator, p: *Path, node: Node, want: ?Type, checks: *Checks) Error!Sym {
        const n = self.tok(node);
        var buf: [2]Node = undefined;
        const args = self.builtinArgs(node, &buf);
        if (std.mem.eql(u8, n, "@as")) {
            if (args.len != 2) return self.fail(node, "@as takes two arguments", .{});
            const ty = try self.typeOf(args[0]);
            const s = try self.expr(p, args[1], ty, checks);
            return .{ .expr = s.expr, .ty = ty, .int = s.int, .boolean = s.boolean, .hist = s.hist };
        }
        if (std.mem.eql(u8, n, "@intCast")) {
            const ty = want orelse return self.fail(node, "tla-zig needs a result type for @intCast; wrap it in @as(T, ...)", .{});
            const s = try self.expr(p, args[0], null, checks);
            return self.checkRange(s, ty, checks, "integer does not fit in destination type", node);
        }
        if (std.mem.eql(u8, n, "@truncate")) {
            const ty = want orelse return self.fail(node, "tla-zig needs a result type for @truncate", .{});
            const s = try self.expr(p, args[0], null, checks);
            return self.wrap(s, ty) catch self.fail(node, "@truncate to types wider than 31 bits is not translated", .{});
        }
        if (std.mem.eql(u8, n, "@intFromBool")) {
            const s = try self.expr(p, args[0], .bool, checks);
            const ty: Type = .{ .int = .{ .signed = false, .bits = 1 } };
            if (s.boolean) |b| return self.intSym(@intFromBool(b), ty);
            return .{ .expr = try self.print("(IF {s} THEN 1 ELSE 0)", .{s.expr}), .ty = ty };
        }
        if (std.mem.eql(u8, n, "@intFromEnum") or std.mem.eql(u8, n, "@backingInt")) {
            var s = try self.expr(p, args[0], null, checks);
            if (self.unionTag(s.ty) != null) s = try self.tagOf(s);
            if (s.ty != .enum_type) return self.fail(node, "{s} needs an enum value tla-zig knows the type of", .{n});
            const en = self.m.enums[s.ty.enum_type];
            const fields = en.fields;
            var e: std.ArrayList(u8) = .empty;
            try e.appendSlice(self.a, "(CASE ");
            for (fields, 0..) |f, i| {
                if (i > 0) try e.appendSlice(self.a, " [] ");
                try e.appendSlice(self.a, try self.print("{s} = {s} -> {s}", .{ s.expr, try self.quote(f), try self.intLit(en.values[i]) }));
            }
            try e.appendSlice(self.a, ")");
            return .{ .expr = e.items, .ty = .comptime_int };
        }
        if (std.mem.eql(u8, n, "@min") or std.mem.eql(u8, n, "@max")) {
            if (args.len != 2) return self.fail(node, "{s} with more than two arguments is not translated", .{n});
            const x = try self.expr(p, args[0], want, checks);
            const y = try self.expr(p, args[1], x.ty, checks);
            const is_min = std.mem.eql(u8, n, "@min");
            const ty = self.minMaxType(p, is_min, .{ args[0], args[1] }, .{ x, y });
            if (x.int != null and y.int != null) return self.intSym(if (is_min) @min(x.int.?, y.int.?) else @max(x.int.?, y.int.?), ty);
            const lx: ?[]const u8 = if (x.expr.len > 200) try self.freshBound() else null;
            const ly: ?[]const u8 = if (y.expr.len > 200) try self.freshBound() else null;
            const ex = lx orelse x.expr;
            const ey = ly orelse y.expr;
            var e = try self.print("(IF {s} {s} {s} THEN {s} ELSE {s})", .{ ex, if (is_min) "<=" else ">=", ey, ex, ey });
            if (ly) |name_| e = try self.print("(LET {s} == {s} IN {s})", .{ name_, y.expr, e });
            if (lx) |name_| e = try self.print("(LET {s} == {s} IN {s})", .{ name_, x.expr, e });
            return .{ .expr = e, .ty = ty };
        }
        if (std.mem.eql(u8, n, "@divTrunc") or std.mem.eql(u8, n, "@divFloor") or std.mem.eql(u8, n, "@mod") or std.mem.eql(u8, n, "@rem") or std.mem.eql(u8, n, "@divExact")) {
            const x = try self.expr(p, args[0], want, checks);
            const y = try self.expr(p, args[1], x.ty, checks);
            const ty = peer(x.ty, y.ty);
            try self.nonZero(y, checks, node);
            if (x.int != null and y.int != null and y.int.? != 0) {
                const a = x.int.?;
                const b = y.int.?;
                const v: i128 = if (std.mem.eql(u8, n, "@divFloor")) @divFloor(a, b) else if (std.mem.eql(u8, n, "@mod")) @mod(a, b) else if (std.mem.eql(u8, n, "@rem")) @rem(a, b) else @divTrunc(a, b);
                return self.checkRange(try self.intSym(v, ty), ty, checks, "integer overflow", node);
            }
            if (std.mem.eql(u8, n, "@mod") or std.mem.eql(u8, n, "@rem")) {
                try checks.append(self.a, try self.assertText(try self.print("{s} > 0", .{y.expr}), "remainder division by zero or negative value", node));
            }
            const e = if (std.mem.eql(u8, n, "@divFloor"))
                try self.print("({s} \\div {s})", .{ x.expr, y.expr })
            else if (std.mem.eql(u8, n, "@mod"))
                try self.print("({s} % {s})", .{ x.expr, y.expr })
            else if (std.mem.eql(u8, n, "@rem"))
                try self.print("(IF {s} < 0 /\\ {s} % {s} # 0 THEN ({s} % {s}) - {s} ELSE {s} % {s})", .{ x.expr, x.expr, y.expr, x.expr, y.expr, y.expr, x.expr, y.expr })
            else
                try self.print("(IF ({s} < 0) # ({s} < 0) /\\ {s} % {s} # 0 THEN ({s} \\div {s}) + 1 ELSE {s} \\div {s})", .{ x.expr, y.expr, x.expr, y.expr, x.expr, y.expr, x.expr, y.expr });
            return self.checkRange(.{ .expr = e, .ty = ty }, ty, checks, "integer overflow", node);
        }
        if (std.mem.eql(u8, n, "@splat")) {
            const ty = inside(want orelse return self.fail(node, "tla-zig needs a result type for @splat", .{}));
            if (ty != .array) return self.fail(node, "@splat is only translated for arrays", .{});
            const v = try self.expr(p, args[0], ty.array.child.*, checks);
            return .{ .expr = try self.print("[{s} \\in 0..{d} |-> {s}]", .{ try self.freshBound(), ty.array.len -| 1, v.expr }), .ty = ty };
        }
        return self.fail(node, "tla-zig can't translate {s} yet; check this file with --engine native", .{n});
    }

    fn switchExpr(self: *Translator, p: *Path, node: Node, want: ?Type, checks: *Checks) Error!Sym {
        const t = self.t;
        const sw = t.fullSwitch(node).?;
        const whole = try self.expr(p, sw.ast.condition, null, checks);
        const subject = if (self.unionTag(whole.ty) != null) try self.tagOf(whole) else whole;
        var arms: std.ArrayList([]const u8) = .empty;
        var taken: std.ArrayList([]const u8) = .empty;
        var other: ?[]const u8 = null;
        var other_checks: Checks = .empty;
        var errors: usize = 0;
        var ty: Type = want orelse .unknown;
        for (sw.ast.cases) |case_node| {
            const case = t.fullSwitchCase(case_node).?;
            var inner: Checks = .empty;
            const saved = p.locals.items.len;
            defer p.locals.shrinkRetainingCapacity(saved);
            if (case.payload_token) |pt| {
                if (t.tokenTag(pt) == .asterisk) return self.fail(case_node, "a `|*x|` capture is only translated in a `switch` statement", .{});
                if (case.inline_token != null) return self.fail(case_node, "`inline` prongs are not translated", .{});
                try p.locals.append(self.a, .{ .name = t.tokenSlice(pt), .val = try self.captured(whole, case.ast.values, case_node), .mutable = false });
            }
            const v = try self.expr(p, case.ast.target_expr, want, &inner);
            if (v.ty == .error_value) errors += 1;
            if (ty == .unknown or ty == .comptime_int or v.ty == .optional) ty = v.ty;
            if (case.ast.values.len == 0) {
                other_checks = inner;
                other = v.expr;
                continue;
            }
            const cond = try self.caseCond(p, subject, case.ast.values, checks);
            for (inner.items) |c| try checks.append(self.a, try self.print("(IF {s} THEN {s} ELSE TRUE)", .{ cond, c }));
            try arms.append(self.a, try self.print("{s} -> {s}", .{ cond, v.expr }));
            try taken.append(self.a, cond);
        }
        // `else` runs only when no other prong does.
        const any = if (taken.items.len > 0) try std.mem.join(self.a, " \\/ ", taken.items) else "FALSE";
        for (other_checks.items) |c| try checks.append(self.a, try self.print("(IF {s} THEN TRUE ELSE {s})", .{ any, c }));
        if (errors > 0 and errors < sw.ast.cases.len) return self.fail(node, "an error in some prongs only is translated where it is returned", .{});
        if (other) |o| try arms.append(self.a, try self.print("OTHER -> {s}", .{o}));
        return .{ .expr = try self.print("(CASE {s})", .{try std.mem.join(self.a, " [] ", arms.items)}), .ty = ty };
    }

    fn caseCond(self: *Translator, p: *Path, subject: Sym, values: []const Node, checks: *Checks) Error![]const u8 {
        const t = self.t;
        var parts: std.ArrayList([]const u8) = .empty;
        for (values) |v| {
            if (t.nodeTag(v) == .switch_range) {
                const lo_node, const hi_node = t.nodeData(v).node_and_node;
                const lo = try self.expr(p, lo_node, subject.ty, checks);
                const hi = try self.expr(p, hi_node, subject.ty, checks);
                try parts.append(self.a, try self.print("({s} <= {s} /\\ {s} <= {s})", .{ lo.expr, subject.expr, subject.expr, hi.expr }));
            } else {
                const x = try self.expr(p, v, subject.ty, checks);
                try parts.append(self.a, try self.print("{s} = {s}", .{ subject.expr, x.expr }));
            }
        }
        return self.print("({s})", .{try std.mem.join(self.a, " \\/ ", parts.items)});
    }

    // -- calls ----------------------------------------------------------------------

    const Target = struct {
        f: usize,
        args: []const Node,
        /// `x` in `x.method(...)`: the method's first argument.
        recv: ?Node = null,
    };

    /// The function a call runs: one in this file, or a method of a struct
    /// declared in this file.
    fn callTarget(self: *Translator, p: *Path, node: Node) ?Target {
        const t = self.t;
        var buf: [1]Node = undefined;
        const call = t.fullCall(&buf, node) orelse return null;
        const args = self.a.dupe(Node, call.ast.params) catch return null;
        const fn_expr = call.ast.fn_expr;
        if (t.nodeTag(fn_expr) == .identifier) {
            const n = self.tok(fn_expr);
            // Inside a struct, a bare name can be one of its functions.
            if (self.this) |x| if (self.m.findMethod(x, n)) |f| return .{ .f = f, .args = args };
            const f = self.m.findFn(n) orelse return null;
            return .{ .f = f, .args = args };
        }
        if (t.nodeTag(fn_expr) != .field_access) return null;
        const lhs, const name_tok = t.nodeData(fn_expr).node_and_token;
        const method = t.tokenSlice(name_tok);
        // `S.method(...)`: called like a plain function.
        if (t.nodeTag(lhs) == .identifier) {
            const n = self.tok(lhs);
            var owner: ?usize = self.m.findStruct(n);
            if (self.this) |x| for (self.m.structs[x].self_names) |sn| if (std.mem.eql(u8, sn, n)) {
                owner = x;
            };
            if (owner) |o| if (lookupLocal(p, n) == null and self.m.findVar(n) == null) {
                const f = self.m.findMethod(o, method) orelse return null;
                return .{ .f = f, .args = args };
            };
            if (self.m.findEnum(n)) |e| if (lookupLocal(p, n) == null and self.m.findVar(n) == null) {
                const f = self.m.findEnumMethod(e, method) orelse return null;
                return .{ .f = f, .args = args };
            };
        }
        // `x.method(...)`: needs the type of `x`.
        const saved = self.diag.*;
        var checks: Checks = .empty;
        const recv = self.pointee(p, lhs, &checks) catch {
            self.diag.* = saved;
            return null;
        };
        const f = switch (recv.ty) {
            .struct_type => |x| self.m.findMethod(x, method),
            .enum_type => |e| self.m.findEnumMethod(e, method),
            else => null,
        } orelse return null;
        return .{ .f = f, .args = args, .recv = lhs };
    }

    /// The arguments of a call, the receiver of a method first.
    fn callArgs(self: *Translator, p: *Path, target: Target, node: Node, checks: *Checks) Error![]Binding {
        const f = self.m.fns[target.f];
        var args: std.ArrayList(Binding) = .empty;
        var params = f.params;
        if (target.recv) |rn| {
            if (f.params.len == 0) return self.fail(node, "`{s}` takes no receiver", .{f.name});
            try args.append(self.a, if (params[0].ptr == .none)
                argument(try self.coerce(try self.pointee(p, rn, checks), params[0].ty))
            else
                try self.pointTo(p, rn, params[0], checks));
            params = f.params[1..];
        }
        if (target.args.len != params.len) return self.fail(node, "wrong number of arguments to `{s}`", .{f.name});
        for (target.args, params) |an, param| try args.append(self.a, switch (param.ptr) {
            .none => argument(try self.expr(p, an, param.ty, checks)),
            .one, .one_const => one: {
                if (self.t.nodeTag(an) == .address_of) break :one try self.pointTo(p, self.t.nodeData(an).node, param, checks);
                // Another pointer, passed on.
                if (self.t.nodeTag(an) == .identifier) if (lookupLocal(p, self.tok(an))) |b| {
                    if (b.alias != null or param.ptr == .one_const) break :one try self.pointTo(p, an, param, checks);
                };
                return self.fail(an, "a pointer argument is translated as `&x`, or a pointer passed on", .{});
            },
            .slice, .slice_const => slice: {
                const sl = try self.sliceOf(p, an, param.ty, checks) orelse
                    return self.fail(an, "a slice argument is translated as `xs[a..b]`, `&xs`, or a slice passed on", .{});
                break :slice .{ .name = "", .val = .{ .expr = "<slice>", .ty = .unknown }, .mutable = false, .slice = sl };
            },
        });
        return args.items;
    }

    fn argument(v: Sym) Binding {
        return .{ .name = "", .val = v, .mutable = false };
    }

    /// The argument for a parameter that points to `node`.
    fn pointTo(self: *Translator, p: *Path, node: Node, param: model.Param, checks: *Checks) Error!Binding {
        const saved = self.diag.*;
        var c1: Checks = .empty;
        const al = (if (param.ptr == .one) aliased: {
            break :aliased if (self.place(p, node, &c1)) |pl| aliasOf(pl) else |err| err;
        } else self.placeToRead(p, node, &c1)) catch |err| {
            // A value without a place, such as `&.{ .x = 1 }`.
            if (err != error.Unsupported or param.ptr == .one) return err;
            self.diag.* = saved;
            return argument(try self.expr(p, node, param.ty, checks));
        };
        try checks.appendSlice(self.a, c1.items);
        return pointerTo(al);
    }

    fn pointerTo(al: Alias) Binding {
        return .{ .name = "", .val = .{ .expr = "<pointer>", .ty = al.ty }, .mutable = false, .alias = al };
    }

    /// The arguments of an action: its parameters, bound by the action.
    fn ownArgs(self: *Translator, f: model.Function) ![]Binding {
        const args = try self.a.alloc(Binding, f.params.len);
        for (args, f.params) |*arg, param| arg.* = argument(.{ .expr = try self.name(param.name), .ty = param.ty });
        return args;
    }

    /// A call to `dotted`, such as `std.debug.assert`, also through a
    /// file-level alias like `const assert = std.debug.assert;`.
    fn isStdCall(self: *Translator, node: Node, comptime dotted: []const u8) ?[]const Node {
        var buf: [1]Node = undefined;
        const call = self.t.fullCall(&buf, node) orelse return null;
        var callee = self.t.getNodeSource(call.ast.fn_expr);
        if (self.t.nodeTag(call.ast.fn_expr) == .identifier) {
            if (self.m.findConst(callee)) |c| callee = self.t.getNodeSource(c.node);
        }
        if (!std.mem.eql(u8, callee, dotted)) return null;
        return self.a.dupe(Node, call.ast.params) catch null;
    }

    /// A call in the middle of an expression: the callee must not change
    /// state. Its paths fold into one `IF` expression.
    fn callExpr(self: *Translator, p: *Path, node: Node, checks: *Checks) Error!Sym {
        if (self.isStdCall(node, "std.math.maxInt")) |args| {
            const ty = try self.typeOf(args[0]);
            if (ty != .int) return self.fail(node, "maxInt needs an integer type", .{});
            return self.intSym(model.typeRange(ty.int).hi, .comptime_int);
        }
        if (self.isStdCall(node, "std.meta.activeTag")) |args| {
            const u = try self.expr(p, args[0], null, checks);
            if (self.unionTag(u.ty) == null) return self.fail(node, "activeTag needs a tagged union", .{});
            return self.tagOf(u);
        }
        if (self.isStdCall(node, "std.math.minInt")) |args| {
            const ty = try self.typeOf(args[0]);
            if (ty != .int) return self.fail(node, "minInt needs an integer type", .{});
            return self.intSym(model.typeRange(ty.int).lo, .comptime_int);
        }
        const target = self.callTarget(p, node) orelse return self.fail(node, "tla-zig can only translate calls to functions in this file", .{});
        const f = self.m.fns[target.f];
        if (f.ret == .error_void or f.ret == .void) return self.fail(node, "call `{s}` in its own statement", .{f.name});
        const args = try self.callArgs(p, target, node, checks);
        return self.foldCall(p, target.f, args, node, checks);
    }

    fn foldCall(self: *Translator, p: *Path, fi: usize, args_in: []const Binding, node: Node, checks: *Checks) Error!Sym {
        const f = self.m.fns[fi];
        var start: Path = .{ .state = try self.a.dupe(Sym, p.state), .locals = p.locals };
        // The caller has made sure of these: learn from them, don't repeat them.
        try start.conds.appendSlice(self.a, p.conds.items);
        try start.conds.appendSlice(self.a, checks.items);
        const given = start.conds.items.len;
        // One path for each number is better, where that is possible.
        if (self.can_split and self.canSplitNumbers(&start, fi, args_in) != null) return self.fail(node, "`{s}` is translated in its own statement", .{f.name});
        const inner = self.folded.items.len;
        const results = try self.runFunction(&start, fi, try self.settled(&start, args_in), node);
        var out: ?[]const u8 = null;
        var ty: Type = f.ret;
        var i = results.items.len;
        // Build the IF chain from the last path backwards.
        while (i > 0) {
            i -= 1;
            const q = results.items[i];
            for (q.state, p.state) |x, y| {
                if (!std.mem.eql(u8, x.expr, y.expr)) return self.fail(node, "`{s}` changes state, so it must be called in its own statement", .{f.name});
            }
            if (q.status != .panicked) for (q.locals.items, p.locals.items) |x, y| {
                if (!std.mem.eql(u8, x.val.expr, y.val.expr)) return self.fail(node, "`{s}` changes what it is given a pointer to, so it must be called in its own statement", .{f.name});
            };
            const value: []const u8 = switch (q.status) {
                .panicked => "FALSE",
                .returned => (q.ret orelse return self.fail(node, "`{s}` must return a value", .{f.name})).expr,
                .errored => return self.fail(node, "`{s}` can return an error; call it in its own statement", .{f.name}),
                else => return self.fail(node, "`{s}` ends without a `return`", .{f.name}),
            };
            if (q.ret) |r| {
                if (ty == .unknown) ty = r.ty;
            }
            const conds = q.conds.items[given..];
            const cond = try self.conj(conds);
            // One of the paths is always taken, so the last needs no
            // condition, unless it has checks to run.
            const checked = std.mem.indexOf(u8, cond, "Assert(") != null;
            if (out orelse @as(?[]const u8, if (checked) "FALSE" else null)) |rest| {
                out = try self.print("(IF {s} THEN {s} ELSE {s})", .{ cond, value, rest });
            } else {
                out = value;
            }
        }
        if (results.items.len == 1 and results.items[0].ret != null and results.items[0].conds.items.len == given) {
            const r = results.items[0].ret.?;
            return .{ .expr = r.expr, .ty = ty, .int = r.int, .boolean = r.boolean, .hist = r.hist };
        }
        var text = out orelse "FALSE";
        // A call used more than once in the text, as in `1 + f(x)` and its
        // check, is written once: else each level doubles it.
        if (self.effects[fi].recursive) {
            var k = self.folded.items.len;
            while (k > inner) {
                k -= 1;
                const call = self.folded.items[k];
                if (std.mem.count(u8, text, call) < 2) continue;
                const n = try self.freshBound();
                text = try self.print("(LET {s} == {s} IN {s})", .{ n, call, try std.mem.replaceOwned(u8, self.a, text, call, n) });
            }
        }
        self.folded.shrinkRetainingCapacity(inner);
        if (text.len > 40) try self.folded.append(self.a, text);
        return .{ .expr = text, .ty = ty };
    }

    /// `args`, with a number for each one that can only be that number.
    fn settled(self: *Translator, p: *const Path, args: []const Binding) ![]const Binding {
        const out = try self.a.dupe(Binding, args);
        for (out) |*arg| {
            if (arg.alias != null or arg.slice != null or arg.val.int != null or arg.val.ty != .int) continue;
            const b = learned(p, arg.val) orelse continue;
            if (b.lo == b.hi) arg.val = try self.intSym(b.lo, arg.val.ty);
        }
        return out;
    }

    fn conj(self: *Translator, conds: []const []const u8) ![]const u8 {
        if (conds.len == 0) return "TRUE";
        if (conds.len == 1) return conds[0];
        var parts: std.ArrayList([]const u8) = .empty;
        for (conds) |c| try parts.append(self.a, try self.print("({s})", .{c}));
        return self.print("({s})", .{try std.mem.join(self.a, " /\\ ", parts.items)});
    }

    /// Runs a function body from `start` with `args` bound to its
    /// parameters. Returns the paths, with defers run and locals dropped.
    fn runFunction(self: *Translator, start: *const Path, fi: usize, args: []const Binding, node: Node) Error!Paths {
        const f = self.m.fns[fi];
        if (self.effects[fi].recursive) {
            // A check has failed already: nothing runs after it.
            const dead = failed(start);
            if (dead or self.active[fi] >= self.attempt.depth) {
                var q = try start.clone(self.a);
                q.status = .panicked;
                if (!dead) try q.conds.append(self.a, try self.assertText("FALSE", "tla-zig: this recursion goes deeper than the TLA+ translation follows; check with --engine native", node));
                return self.single(q);
            }
        }
        self.active[fi] += 1;
        defer self.active[fi] -= 1;
        self.depth += 1;
        defer self.depth -= 1;
        try self.ret_types.append(self.a, f.ret);
        defer _ = self.ret_types.pop();
        var p = try start.clone(self.a);
        const saved_locals = p.locals.items.len;
        for (f.params, args) |param, arg| {
            var b = arg;
            b.name = param.name;
            if (b.alias == null and b.slice == null) b.val.ty = param.ty;
            try p.locals.append(self.a, b);
        }
        p.frame = saved_locals;
        const outer_reading = self.reading;
        self.reading = false;
        defer self.reading = outer_reading;
        const saved_this = self.this;
        self.this = f.owner;
        defer self.this = saved_this;
        var paths: Paths = .empty;
        try paths.append(self.a, p);
        const outer_returning = self.returning;
        self.returning = false;
        defer self.returning = outer_returning;
        paths = try self.block(paths, f.body);
        for (paths.items) |*q| {
            q.frame = start.frame;
            q.locals.shrinkRetainingCapacity(saved_locals);
            if (q.status == .running) q.status = .returned;
        }
        return paths;
    }

    /// Runs the defers past the first `keep`, last one first.
    fn runDefers(self: *Translator, paths: Paths, keep: usize) Error!Paths {
        var out: Paths = .empty;
        var work = paths;
        while (work.items.len > 0) {
            var next: Paths = .empty;
            for (work.items) |*q| {
                if (q.defers.items.len <= keep) {
                    try out.append(self.a, q.*);
                    continue;
                }
                const d = q.defers.pop().?;
                if (d.err_only and q.status != .errored) {
                    try next.append(self.a, q.*);
                    continue;
                }
                const status = q.status;
                const ret = q.ret;
                const err = q.err;
                const val = q.val;
                const label = q.label;
                if (status == .panicked) {
                    try out.append(self.a, q.*);
                    continue;
                }
                q.status = .running;
                var one: Paths = .empty;
                try one.append(self.a, q.*);
                const after = try self.stmt(one, d.node);
                for (after.items) |*r| {
                    if (r.status == .running) {
                        r.status = status;
                        r.ret = ret;
                        r.err = err;
                        r.val = val;
                        r.label = label;
                    }
                    try next.append(self.a, r.*);
                }
            }
            work = next;
        }
        return out;
    }

    // -- statements ---------------------------------------------------------------

    fn block(self: *Translator, paths: Paths, node: Node) Error!Paths {
        return self.blockIn(paths, node, .statement);
    }

    /// Runs `node`. In value mode, `Path.val` is what `break :label` gave,
    /// or void when the end of the block was reached.
    fn blockIn(self: *Translator, paths: Paths, node: Node, mode: Mode) Error!Paths {
        var buf: [2]Node = undefined;
        const stmts = self.t.blockStatements(&buf, node) orelse return self.stmt(paths, node);
        const owned = try self.a.dupe(Node, stmts);
        const label = self.blockLabel(node);
        if (label != null) try self.pushTarget(label, false, mode);
        defer if (label != null) {
            _ = self.targets.pop();
        };
        var cur = paths;
        // Defers run when their block ends, however it ends.
        const keep = if (paths.items.len > 0) paths.items[0].defers.items.len else 0;
        for (owned) |st| cur = try self.stmt(cur, st);
        cur = try self.runDefers(cur, keep);
        for (cur.items) |*q| {
            if (q.status == .running) q.val = .{ .expr = "<void>", .ty = .void };
            if (label != null and q.status == .broke and q.label != null and std.mem.eql(u8, q.label.?, label.?)) {
                q.status = .running;
                q.label = null;
            }
        }
        return cur;
    }

    /// `blk` in `blk: { ... }`.
    fn blockLabel(self: *Translator, node: Node) ?[]const u8 {
        const t = self.t;
        const brace = t.nodeMainToken(node);
        if (brace < 2 or t.tokenTag(brace - 1) != .colon or t.tokenTag(brace - 2) != .identifier) return null;
        return t.tokenSlice(brace - 2);
    }

    fn pushTarget(self: *Translator, label: ?[]const u8, is_loop: bool, mode: Mode) !void {
        try self.targets.append(self.a, .{
            .label = label,
            .is_loop = is_loop,
            .want = if (mode == .value) mode.value else null,
            .returning = self.returning,
        });
    }

    /// `break`, `break :label`, `break v`, `break :label v`, `continue`,
    /// `continue :label`.
    fn jump(self: *Translator, p_in: Path, node: Node, out: *Paths) Error!void {
        const t = self.t;
        var p = p_in;
        const label_tok, const value = t.nodeData(node).opt_token_and_opt_node;
        p.label = if (label_tok.unwrap()) |tk| t.tokenSlice(tk) else null;
        const status: Status = if (t.nodeTag(node) == .@"break") .broke else .continued;
        const vn = value.unwrap() orelse {
            p.status = status;
            p.val = .{ .expr = "<void>", .ty = .void };
            return out.append(self.a, p);
        };
        var i = self.targets.items.len;
        const target = while (i > 0) {
            i -= 1;
            const x = self.targets.items[i];
            if (if (p.label) |l| x.label != null and std.mem.eql(u8, l, x.label.?) else x.is_loop) break x;
        } else return self.fail(node, "tla-zig can't find where this goes", .{});
        self.returning = target.returning;
        var vals: std.ArrayList(Valued) = .empty;
        try self.valueOf(p, vn, target.want, &vals);
        for (vals.items) |v| {
            var q = v.path;
            if (q.status == .running) {
                q.status = status;
                q.label = p.label;
                q.val = v.val;
            }
            try out.append(self.a, q);
        }
    }

    fn stmt(self: *Translator, paths: Paths, node: Node) Error!Paths {
        var out: Paths = .empty;
        for (paths.items) |p| {
            if (p.status != .running or p.impossible or failed(&p)) {
                var q = p;
                // Nothing runs after a check that fails.
                if (q.status == .running) q.status = .panicked;
                try out.append(self.a, q);
                continue;
            }
            try self.exec(p, node, &out);
            if (out.items.len > max_paths) {
                self.too_large = true;
                return self.fail(node, "this code has too many paths to write out as TLA+", .{});
            }
        }
        return out;
    }

    fn single(self: *Translator, p: Path) !Paths {
        var ps: Paths = .empty;
        try ps.append(self.a, p);
        return ps;
    }

    fn addChecks(self: *Translator, p: *Path, checks: Checks) !void {
        try p.conds.appendSlice(self.a, checks.items);
    }

    fn exec(self: *Translator, p_in: Path, node: Node, out: *Paths) Error!void {
        const t = self.t;
        const outer_returning = self.returning;
        self.returning = false;
        defer self.returning = outer_returning;
        var p = p_in;
        switch (t.nodeTag(node)) {
            .block_two, .block_two_semicolon, .block, .block_semicolon => {
                const r = try self.block(try self.single(p), node);
                try out.appendSlice(self.a, r.items);
            },
            .simple_var_decl, .local_var_decl, .aligned_var_decl => {
                const vd = t.fullVarDecl(node).?;
                const n = t.tokenSlice(vd.ast.mut_token + 1);
                const mutable = t.tokenTag(vd.ast.mut_token) == .keyword_var;
                const ptr_type = if (vd.ast.type_node.unwrap()) |tn| t.fullPtrType(tn) else null;
                const ty: ?Type = if (vd.ast.type_node.unwrap()) |tn| (if (ptr_type == null) try self.typeOf(tn) else null) else null;
                const init_node = vd.ast.init_node.unwrap() orelse return self.fail(node, "local `{s}` needs a value", .{n});
                var checks: Checks = .empty;
                const wants_slice = ptr_type != null and ptr_type.?.size == .slice;
                var pointer: ?Binding = null;
                if (t.nodeTag(init_node) == .identifier) {
                    // A copy of a pointer points to the same place.
                    if (lookupLocal(&p, self.tok(init_node))) |b| if (b.alias != null or b.slice != null) {
                        pointer = b.*;
                    };
                }
                if (pointer == null and t.nodeTag(init_node) == .address_of and !wants_slice) {
                    // `const x = &place;`: index expressions are fixed now.
                    pointer = pointerTo(try self.placeToRead(&p, t.nodeData(init_node).node, &checks));
                } else if (t.fullSlice(init_node) != null or wants_slice) {
                    const child = if (ptr_type) |pt| try self.typeOf(pt.ast.child_type) else null;
                    if (try self.sliceOf(&p, init_node, child, &checks)) |sl|
                        pointer = .{ .name = n, .val = .{ .expr = "<slice>", .ty = .unknown }, .mutable = false, .slice = sl };
                }
                if (pointer) |*b| {
                    try self.addChecks(&p, checks);
                    b.name = n;
                    var ways: std.ArrayList(Pointed) = .empty;
                    try self.splitLength(p, b.*, &ways);
                    for (ways.items) |*w| {
                        try w.path.locals.append(self.a, w.b);
                        try out.append(self.a, w.path);
                    }
                    return;
                }
                if (t.nodeTag(init_node) == .identifier and std.mem.eql(u8, self.tok(init_node), "undefined")) {
                    try p.locals.append(self.a, .{ .name = n, .val = .{ .expr = "<undefined>", .ty = ty orelse .unknown }, .mutable = true });
                    try out.append(self.a, p);
                    return;
                }
                var results: std.ArrayList(Valued) = .empty;
                try self.valueOf(p, init_node, ty, &results);
                const is_comptime = !mutable and self.isComptime(&p, init_node);
                for (results.items) |*r| {
                    var v = r.val;
                    if (ty) |tt| v.ty = tt;
                    if (r.path.status == .running) try r.path.locals.append(self.a, .{ .name = n, .val = v, .mutable = mutable, .is_comptime = is_comptime });
                    try out.append(self.a, r.path);
                }
            },
            .assign, .assign_add, .assign_sub, .assign_mul, .assign_div, .assign_mod, .assign_add_wrap, .assign_sub_wrap, .assign_mul_wrap, .assign_add_sat, .assign_sub_sat, .assign_mul_sat => {
                try self.assign(p, node, out);
            },
            .if_simple, .@"if" => {
                try self.ifNode(p, node, .statement, out);
            },
            .@"switch", .switch_comma => try self.switchNode(p, node, .statement, out),
            .@"return" => {
                if (t.nodeData(node).opt_node.unwrap()) |v| {
                    var results: std.ArrayList(Valued) = .empty;
                    self.returning = true;
                    try self.valueOf(p, v, self.currentRet(), &results);
                    for (results.items) |*r| {
                        if (r.path.status == .running and r.val.ty == .error_value) {
                            r.path.status = .errored;
                            r.path.err = r.val;
                        }
                        if (r.path.status == .running) {
                            r.path.status = .returned;
                            r.path.ret = r.val;
                        }
                        try out.append(self.a, r.path);
                    }
                    return;
                }
                p.status = .returned;
                try out.append(self.a, p);
            },
            .unreachable_literal => {
                try p.conds.append(self.a, try self.assertText("FALSE", "reached unreachable code", node));
                p.status = .panicked;
                try out.append(self.a, p);
            },
            .@"defer", .@"errdefer" => {
                const body = t.nodeData(node).node;
                try p.defers.append(self.a, .{ .node = body, .err_only = t.nodeTag(node) == .@"errdefer" });
                try out.append(self.a, p);
            },
            .@"break", .@"continue" => {
                // Its value belongs to the target, not to this statement.
                try self.jump(p, node, out);
            },
            .for_simple, .@"for" => try self.forLoop(p, node, .statement, out),
            .while_simple, .while_cont, .@"while" => try self.whileLoop(p, node, .statement, out),
            .@"try" => {
                const inner = t.nodeData(node).node;
                const target = self.callTarget(&p, inner) orelse return self.fail(node, "`try` is only translated on calls to functions in this file", .{});
                var results: std.ArrayList(Valued) = .empty;
                try self.callStmt(p, inner, target, &results);
                for (results.items) |r| try out.append(self.a, r.path);
            },
            .@"catch" => {
                try self.catchNode(p, node, .statement, out);
            },
            .call_one, .call_one_comma, .call, .call_comma => {
                if (self.isStdCall(node, "std.debug.assert")) |args| {
                    var results: std.ArrayList(Valued) = .empty;
                    try self.splitValue(p, args[0], .bool, &results);
                    for (results.items) |*r| {
                        const ok = r.val.boolean orelse false;
                        if (r.path.status == .running and !ok) {
                            const text = if (r.val.boolean != null) "FALSE" else r.val.expr;
                            try r.path.conds.append(self.a, try self.assertText(text, "reached unreachable code (assertion failed)", node));
                        }
                        try out.append(self.a, r.path);
                    }
                    return;
                }
                const target = self.callTarget(&p, node) orelse return self.fail(node, "tla-zig can only translate calls to functions in this file", .{});
                var results: std.ArrayList(Valued) = .empty;
                try self.callStmt(p, node, target, &results);
                for (results.items) |r| try out.append(self.a, r.path);
            },
            .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => {
                if (std.mem.eql(u8, self.tok(node), "@panic")) {
                    var buf: [2]Node = undefined;
                    const args = self.builtinArgs(node, &buf);
                    var msg: []const u8 = "panic";
                    if (args.len == 1 and t.nodeTag(args[0]) == .string_literal) {
                        const raw = self.tok(args[0]);
                        msg = raw[1 .. raw.len - 1];
                    }
                    try p.conds.append(self.a, try self.assertText("FALSE", msg, node));
                    p.status = .panicked;
                    try out.append(self.a, p);
                    return;
                }
                return self.fail(node, "tla-zig can't translate the statement `{s}`", .{t.getNodeSource(node)});
            },
            else => return self.fail(node, "tla-zig can't translate the statement `{s}` yet; check this file with --engine native", .{t.getNodeSource(node)}),
        }
    }

    /// Both branches of `if` on path `p`, where the condition is `value`.
    fn ifBranches(self: *Translator, p_in: Path, value: Sym, fi: Ast.full.If, node: Node, mode: Mode, out: *Paths) Error!void {
        var p = p_in;
        const cond = if (fi.payload_token != null) try self.notNull(value, node) else value;
        const capture: ?Binding = if (fi.payload_token) |pt| try self.optionalCapture(&p, value, pt, fi.ast.cond_expr) else null;
        if (cond.boolean orelse true) {
            var q = if (cond.boolean == null) try p.clone(self.a) else p;
            if (cond.boolean == null) try q.conds.append(self.a, cond.expr);
            try self.branch(q, fi.ast.then_expr, capture, mode, out);
        }
        if (!(cond.boolean orelse false)) {
            if (cond.boolean == null) try p.conds.append(self.a, try self.print("~({s})", .{cond.expr}));
            const e = fi.ast.else_expr.unwrap() orelse return out.append(self.a, p);
            try self.branch(p, e, null, mode, out);
        }
    }

    /// What a branch is for: to run, or to give a value of a type.
    const Mode = union(enum) { statement, value: ?Type };

    /// Runs one branch of an `if`, `switch` or `catch`, with its capture. In
    /// value mode, `Path.val` holds the value on each path that goes on.
    fn branch(self: *Translator, p_in: Path, node: Node, capture: ?Binding, mode: Mode, out: *Paths) Error!void {
        const t = self.t;
        var p = p_in;
        const saved = p.locals.items.len;
        if (capture) |c| try p.locals.append(self.a, c);
        const from = out.items.len;
        var buf: [2]Node = undefined;
        if (mode == .value and !self.leaves(node) and t.blockStatements(&buf, node) == null) {
            var vals: std.ArrayList(Valued) = .empty;
            try self.valueOf(p, node, mode.value, &vals);
            for (vals.items) |v| {
                var q = v.path;
                if (q.status == .running) q.val = v.val;
                try out.append(self.a, q);
            }
        } else {
            const r = try self.blockIn(try self.single(p), node, mode);
            try out.appendSlice(self.a, r.items);
        }
        for (out.items[from..]) |*q| q.locals.shrinkRetainingCapacity(@min(saved, q.locals.items.len));
    }

    /// Whether running `node` never goes on to what follows it.
    fn leaves(self: *Translator, node: Node) bool {
        return switch (self.t.nodeTag(node)) {
            .@"return", .unreachable_literal, .@"break", .@"continue" => true,
            .builtin_call_two, .builtin_call_two_comma => std.mem.eql(u8, self.tok(node), "@panic"),
            else => false,
        };
    }

    fn ifNode(self: *Translator, p: Path, node: Node, mode: Mode, out: *Paths) Error!void {
        const t = self.t;
        const fi = t.fullIf(node).?;
        if (fi.error_token) |et| {
            // `if (f()) |v| ... else |err| ...`
            var results: std.ArrayList(Valued) = .empty;
            try self.fallible(p, fi.ast.cond_expr, node, &results);
            for (results.items) |r| {
                var q = r.path;
                if (q.status == .errored) {
                    q.status = .running;
                    const b: Binding = .{ .name = t.tokenSlice(et), .val = q.err.?, .mutable = false };
                    try self.branch(q, fi.ast.else_expr.unwrap().?, b, mode, out);
                } else if (q.status == .running) {
                    var b: ?Binding = null;
                    if (fi.payload_token) |pt| {
                        if (t.tokenTag(pt) == .asterisk) return self.fail(node, "a `|*v|` capture of a returned value is not translated", .{});
                        b = .{ .name = t.tokenSlice(pt), .val = r.val, .mutable = false };
                    }
                    try self.branch(q, fi.ast.then_expr, b, mode, out);
                } else try out.append(self.a, q);
            }
            return;
        }
        var conds: std.ArrayList(Valued) = .empty;
        try self.splitValue(p, fi.ast.cond_expr, if (fi.payload_token == null) .bool else null, &conds);
        for (conds.items) |c| {
            if (c.path.status == .running)
                try self.ifBranches(c.path, c.val, fi, node, mode, out)
            else
                try out.append(self.a, c.path);
        }
    }

    /// `f() catch rhs`, `f() catch |err| rhs`.
    fn catchNode(self: *Translator, p: Path, node: Node, mode: Mode, out: *Paths) Error!void {
        const t = self.t;
        const lhs, const rhs = t.nodeData(node).node_and_node;
        const after = t.nodeMainToken(node) + 1;
        var results: std.ArrayList(Valued) = .empty;
        try self.fallible(p, lhs, node, &results);
        for (results.items) |r| {
            var q = r.path;
            if (q.status == .errored) {
                q.status = .running;
                if (t.nodeTag(rhs) == .unreachable_literal and isTag(q.err.?.expr)) {
                    const e = q.err.?.expr;
                    const msg = try self.print("attempt to unwrap error: {s}", .{e[1 .. e.len - 1]});
                    try q.conds.append(self.a, try self.assertText("FALSE", msg, node));
                    q.status = .panicked;
                    try out.append(self.a, q);
                    continue;
                }
                const b: ?Binding = if (t.tokenTag(after) == .pipe) .{ .name = t.tokenSlice(after + 1), .val = q.err.?, .mutable = false } else null;
                try self.branch(q, rhs, b, mode, out);
            } else {
                if (mode == .value and q.status == .running) q.val = try self.coerce(r.val, mode.value);
                try out.append(self.a, q);
            }
        }
    }

    /// The call `node`, with the paths where it returns an error `errored`.
    fn fallible(self: *Translator, p_in: Path, node_in: Node, whole: Node, out: *std.ArrayList(Valued)) Error!void {
        var p = p_in;
        var node = node_in;
        while (self.t.nodeTag(node) == .grouped_expression) node = self.t.nodeData(node).node_and_token[0];
        const target = self.callTarget(&p, node) orelse
            return self.fail(whole, "errors are only translated from calls to functions in this file", .{});
        try self.callStmt(p, node, target, out);
    }

    /// Outside `return`, `try`, `catch` and `if ... else |err|`, a call that
    /// can fail gives an error union, which has no value here.
    fn noErrorUnion(self: *Translator, target: Target, node: Node) Error!void {
        const f = self.m.fns[target.f];
        if (f.ret_error and !self.returning)
            return self.fail(node, "handle the error of `{s}` where it is called, with `try`, `catch` or `if ... else |err|`", .{f.name});
    }

    /// `|v|` or `|*v|` on the optional `opt`, the value of `node`.
    fn optionalCapture(self: *Translator, p: *Path, opt: Sym, pt: Ast.TokenIndex, node: Node) Error!Binding {
        const t = self.t;
        if (opt.ty != .optional) return self.fail(node, "a capture needs an optional", .{});
        const by_ptr = t.tokenTag(pt) == .asterisk;
        const ty = opt.ty.optional.*;
        var b: Binding = .{ .name = t.tokenSlice(if (by_ptr) pt + 1 else pt), .val = .{ .expr = opt.expr, .ty = ty, .int = opt.int, .hist = opt.hist }, .mutable = false };
        if (by_ptr) {
            var checks: Checks = .empty;
            b.alias = try self.placeToRead(p, node, &checks);
            b.alias.?.ty = ty;
        }
        return b;
    }

    /// Whether `node` calls a function that may change state or fail, or may
    /// leave the normal flow.
    fn hasEffect(self: *Translator, node: Node) bool {
        return self.scan(node, .effect);
    }

    /// What to look for in the code at `node`, leaving out the parts that
    /// already have a value.
    const Look = enum { effect, change, recursion };

    fn scan(self: *Translator, node: Node, look: Look) bool {
        const t = self.t;
        var i = t.firstToken(node);
        const last = t.lastToken(node);
        outer: while (i <= last) : (i += 1) {
            for (self.known.items) |k| if (k.depth == self.depth and t.firstToken(k.node) == i and t.lastToken(k.node) <= last) {
                i = t.lastToken(k.node);
                continue :outer;
            };
            switch (t.tokenTag(i)) {
                .keyword_try, .keyword_catch, .keyword_return, .keyword_error, .keyword_break, .keyword_continue => if (look == .effect) return true,
                .builtin => if (look == .effect and std.mem.eql(u8, t.tokenSlice(i), "@panic")) return true,
                .identifier => if (t.tokenTag(i + 1) == .l_paren) {
                    for (self.m.fns, self.effects) |f, e| {
                        if (!std.mem.eql(u8, f.name, t.tokenSlice(i))) continue;
                        if (switch (look) {
                            .effect => f.writesArgs() or f.ret_error or e.writes_state or e.recursive,
                            .change => f.writesArgs() or e.writes_state,
                            .recursion => e.recursive,
                        }) return true;
                    }
                },
                else => {},
            }
        }
        return false;
    }

    /// The operands of `node` that run before it, in order.
    fn operands(self: *Translator, node: Node) Error![]const Node {
        const t = self.t;
        return switch (t.nodeTag(node)) {
            .bool_not, .negation, .negation_wrap, .deref => self.a.dupe(Node, &.{t.nodeData(node).node}),
            .unwrap_optional, .field_access => self.a.dupe(Node, &.{t.nodeData(node).node_and_token[0]}),
            .array_access, .equal_equal, .bang_equal, .less_than, .greater_than, .less_or_equal, .greater_or_equal, .add, .sub, .mul, .div, .mod, .add_wrap, .sub_wrap, .mul_wrap, .add_sat, .sub_sat, .mul_sat => self.a.dupe(Node, &t.nodeData(node).node_and_node),
            .builtin_call_two, .builtin_call_two_comma, .builtin_call, .builtin_call_comma => b: {
                var buf: [2]Node = undefined;
                const args = self.builtinArgs(node, &buf);
                break :b self.a.dupe(Node, if (std.mem.eql(u8, self.tok(node), "@as") and args.len == 2) args[1..] else args);
            },
            else => &.{},
        };
    }

    /// Gives a value to the first of `list` that has an effect, on each path
    /// through it, and runs `node` again with it. The ones before keep the
    /// value they have now. `false` when none has an effect.
    fn hoist(self: *Translator, p_in: Path, node: Node, list: []const Node, params: ?[]const model.Param, again: Again, out: *std.ArrayList(Valued)) Error!bool {
        const t = self.t;
        const wanted: ?Type = switch (again) {
            .value => |want| switch (t.nodeTag(node)) {
                .add, .sub, .mul, .div, .mod, .add_wrap, .sub_wrap, .mul_wrap, .add_sat, .sub_sat, .mul_sat, .negation => want,
                .builtin_call_two, .builtin_call_two_comma => if (std.mem.eql(u8, self.tok(node), "@as"))
                    try self.typeOf(t.nodeData(node).opt_node_and_opt_node[0].unwrap().?)
                else if (std.mem.eql(u8, self.tok(node), "@min") or std.mem.eql(u8, self.tok(node), "@max")) want else null,
                else => null,
            },
            .call => null,
        };
        const at = for (list, 0..) |x, i| {
            if (params) |ps| if (ps[i].ptr != .none) continue;
            if (self.knownValue(x) == null and self.hasEffect(x)) break i;
        } else return false;
        var p = p_in;
        const outer = self.known.items.len;
        defer self.known.shrinkRetainingCapacity(outer);
        if (self.scan(list[at], .change)) for (list[0..at], 0..) |x, i| {
            if (self.knownValue(x) != null) continue;
            // `xs[f()]` reads `xs` after the call.
            if (t.nodeTag(node) == .array_access) continue;
            if (params) |ps| if (ps[i].ptr != .none) {
                const to = if (t.nodeTag(x) == .address_of) t.nodeData(x).node else x;
                if (self.fixedPlace(to)) continue;
                return self.fail(x, "call `{s}` in its own statement first; a later argument may change what this one points to", .{t.getNodeSource(node)});
            };
            switch (t.nodeTag(x)) {
                .number_literal, .enum_literal, .error_value, .string_literal => continue,
                .identifier => if (std.mem.eql(u8, self.tok(x), "null")) continue,
                else => {},
            }
            var checks: Checks = .empty;
            const v = try self.expr(&p, x, if (params) |ps| ps[i].ty else wanted, &checks);
            try self.addChecks(&p, checks);
            try self.known.append(self.a, .{ .node = x, .val = v, .depth = self.depth });
        };
        var vals: std.ArrayList(Valued) = .empty;
        try self.splitValue(p, list[at], if (params) |ps| ps[at].ty else wanted, &vals);
        const before = self.known.items.len;
        for (vals.items) |x| {
            if (x.path.status != .running) {
                try out.append(self.a, x);
                continue;
            }
            self.known.shrinkRetainingCapacity(before);
            try self.known.append(self.a, .{ .node = list[at], .val = x.val, .depth = self.depth });
            switch (again) {
                .value => |want| try self.splitValue(x.path, node, want, out),
                .call => |target| try self.callStmt(x.path, node, target, out),
            }
            if (out.items.len > max_paths) {
                self.too_large = true;
                return self.fail(node, "this code has too many paths to write out as TLA+", .{});
            }
        }
        return true;
    }

    /// Whether `node` names the same place whatever the state is: `xs[1].y`.
    fn fixedPlace(self: *Translator, node: Node) bool {
        const t = self.t;
        return switch (t.nodeTag(node)) {
            .identifier => true,
            .field_access => self.fixedPlace(t.nodeData(node).node_and_token[0]),
            .array_access => self.fixedPlace(t.nodeData(node).node_and_node[0]) and t.nodeTag(t.nodeData(node).node_and_node[1]) == .number_literal,
            else => false,
        };
    }

    const Again = union(enum) { value: ?Type, call: Target };

    /// Gives the values of one expression one type, as Zig does: `null` on
    /// one path makes the others optional.
    fn sameType(self: *Translator, vals: []Valued) !void {
        var ty: Type = .unknown;
        var optional: ?Type = null;
        var is_null = false;
        for (vals) |v| {
            if (v.path.status != .running) continue;
            if (std.mem.eql(u8, v.val.expr, "NULL")) is_null = true;
            if (v.val.ty == .optional) optional = v.val.ty else if (v.val.ty != .error_value) ty = peer(ty, v.val.ty);
        }
        if (optional == null and is_null and ty != .unknown) {
            const child = try self.a.create(Type);
            child.* = ty;
            optional = .{ .optional = child };
        }
        for (vals) |*v| {
            if (v.path.status != .running or v.val.ty == .error_value) continue;
            if (optional) |o| v.val.ty = o else if (ty == .int and (v.val.ty == .comptime_int or v.val.ty == .int)) v.val.ty = ty;
        }
    }

    /// The value of `node`, which may call functions that change state: a
    /// call becomes one path per way through it, in the order Zig runs them.
    fn splitValue(self: *Translator, p_in: Path, node: Node, want: ?Type, out: *std.ArrayList(Valued)) Error!void {
        const t = self.t;
        var p = p_in;
        if (self.knownValue(node)) |v| return out.append(self.a, .{ .path = p, .val = try self.coerce(v, want) });
        // Recursion stays small when each way through it is its own path.
        const recursion = self.scan(node, .recursion);
        if (!recursion and try self.splitLiterals(p, node, want, out)) return;
        if (!recursion or self.attempt.fold) {
            const saved = self.diag.*;
            var q = try p.clone(self.a);
            var checks: Checks = .empty;
            const outer = self.can_split;
            self.can_split = true;
            const tried = self.expr(&q, node, want, &checks);
            self.can_split = outer;
            if (tried) |v| {
                try self.addChecks(&q, checks);
                return out.append(self.a, .{ .path = q, .val = v });
            } else |err| if (err != error.Unsupported or !self.hasEffect(node)) return err;
            self.diag.* = saved;
        }
        switch (t.nodeTag(node)) {
            .grouped_expression => return self.splitValue(p, t.nodeData(node).node_and_token[0], want, out),
            .@"try" => return self.valueOf(p, node, want, out),
            .call_one, .call_one_comma, .call, .call_comma => if (self.callTarget(&p, node)) |target| {
                try self.noErrorUnion(target, node);
                const from = out.items.len;
                try self.callStmt(p, node, target, out);
                for (out.items[from..]) |*v| if (v.path.status == .running) {
                    v.val = try self.coerce(v.val, want);
                };
                return;
            },
            .if_simple, .@"if", .@"switch", .switch_comma, .@"catch", .block_two, .block_two_semicolon, .block, .block_semicolon, .for_simple, .@"for", .while_simple, .while_cont, .@"while" => {
                var paths: Paths = .empty;
                const mode: Mode = .{ .value = want };
                switch (t.nodeTag(node)) {
                    .if_simple, .@"if" => try self.ifNode(p, node, mode, &paths),
                    .@"catch" => try self.catchNode(p, node, mode, &paths),
                    .@"switch", .switch_comma => try self.switchNode(p, node, mode, &paths),
                    .for_simple, .@"for" => try self.forLoop(p, node, mode, &paths),
                    .while_simple, .while_cont, .@"while" => try self.whileLoop(p, node, mode, &paths),
                    else => paths = try self.blockIn(try self.single(p), node, mode),
                }
                const from = out.items.len;
                for (paths.items) |q| try out.append(self.a, .{ .path = q, .val = q.val orelse .{ .expr = "<none>", .ty = .unknown } });
                try self.sameType(out.items[from..]);
                return;
            },
            .@"orelse" => {
                const lhs_node, const rhs_node = t.nodeData(node).node_and_node;
                var opts: std.ArrayList(Valued) = .empty;
                try self.splitValue(p, lhs_node, null, &opts);
                for (opts.items) |*o| {
                    if (o.path.status != .running) {
                        try out.append(self.a, o.*);
                        continue;
                    }
                    const some = try self.notNull(o.val, node);
                    const child = o.val.ty.optional.*;
                    var none = try o.path.clone(self.a);
                    if (some.boolean == null) try none.conds.append(self.a, try self.print("~({s})", .{some.expr}));
                    var paths: Paths = .empty;
                    if (some.boolean != true) try self.branch(none, rhs_node, null, .{ .value = want orelse child }, &paths);
                    var ty = child;
                    for (paths.items) |q| {
                        if (q.val) |v| if (v.ty == .optional) {
                            ty = v.ty;
                        };
                        try out.append(self.a, .{ .path = q, .val = q.val orelse .{ .expr = "<none>", .ty = .unknown } });
                    }
                    if (some.boolean == false) continue;
                    if (some.boolean == null) try o.path.conds.append(self.a, some.expr);
                    try out.append(self.a, .{ .path = o.path, .val = try self.coerce(.{ .expr = o.val.expr, .ty = ty, .int = o.val.int, .hist = o.val.hist }, want) });
                }
                return;
            },
            // The right side runs only when the left side lets it.
            .bool_and, .bool_or => {
                const lhs_node, const rhs_node = t.nodeData(node).node_and_node;
                const is_and = t.nodeTag(node) == .bool_and;
                var left: std.ArrayList(Valued) = .empty;
                try self.splitValue(p, lhs_node, .bool, &left);
                for (left.items) |*l| {
                    if (l.path.status != .running) {
                        try out.append(self.a, l.*);
                        continue;
                    }
                    if (l.val.boolean) |b| {
                        if (b == is_and) try self.splitValue(l.path, rhs_node, .bool, out) else try out.append(self.a, l.*);
                        continue;
                    }
                    var stop = try l.path.clone(self.a);
                    const no = try self.print("~({s})", .{l.val.expr});
                    try stop.conds.append(self.a, if (is_and) no else l.val.expr);
                    try out.append(self.a, .{ .path = stop, .val = self.boolSym(!is_and) });
                    try l.path.conds.append(self.a, if (is_and) l.val.expr else no);
                    try self.splitValue(l.path, rhs_node, .bool, out);
                }
                return;
            },
            else => {},
        }
        // Operands run in order, and later ones read the state earlier ones leave.
        if (try self.hoist(p, node, try self.operands(node), null, .{ .value = want }, out)) return;
        var checks: Checks = .empty;
        const v = try self.expr(&p, node, want, &checks); // or fails, and says why
        try self.addChecks(&p, checks);
        try out.append(self.a, .{ .path = p, .val = v });
    }

    fn currentRet(self: *Translator) ?Type {
        if (self.ret_types.items.len == 0) return null;
        const r = self.ret_types.items[self.ret_types.items.len - 1];
        return if (r == .unknown) null else r;
    }

    const Valued = struct { path: Path, val: Sym };

    /// The value of `node` on path `p`. A call to a function in the file
    /// may split the path, so this returns one value per resulting path.
    /// A search such as `find(key)`, which returns one of a few indexes or
    /// `null`: one path for each keeps the index a number, so loops and
    /// array accesses that use it stay small.
    fn splitLiterals(self: *Translator, p_in: Path, node: Node, want: ?Type, out: *std.ArrayList(Valued)) Error!bool {
        const max_literals = 8;
        var p = try p_in.clone(self.a);
        const target = self.callTarget(&p, node) orelse return false;
        const f = self.m.fns[target.f];
        if (f.ret_error or f.writesArgs()) return false;
        const ret = if (f.ret == .optional) f.ret.optional.* else f.ret;
        if (ret != .int) return false;
        const saved = self.diag.*;
        var vals: std.ArrayList(Valued) = .empty;
        self.callStmt(p, node, target, &vals) catch |err| {
            if (err != error.Unsupported) return err;
            self.diag.* = saved;
            return false;
        };
        if (vals.items.len < 2 or vals.items.len > max_literals) return false;
        for (vals.items) |v| {
            if (v.path.status == .panicked) continue;
            if (v.path.status != .running) return false;
            if (v.val.int == null and !std.mem.eql(u8, v.val.expr, "NULL")) return false;
        }
        for (vals.items) |*v| if (v.path.status == .running) {
            v.val = try self.coerce(v.val, want);
        };
        try out.appendSlice(self.a, vals.items);
        return true;
    }

    fn valueOf(self: *Translator, p_in: Path, node: Node, want: ?Type, out: *std.ArrayList(Valued)) Error!void {
        const t = self.t;
        var p = p_in;
        var inner = node;
        var is_try = false;
        if (t.nodeTag(inner) == .@"try") {
            inner = t.nodeData(inner).node;
            is_try = true;
        }
        if (self.callTarget(&p, inner)) |target| {
            const f = self.m.fns[target.f];
            if (is_try or f.ret == .void or f.ret == .error_void or f.writesArgs() or self.effects[target.f].writes_state or self.effects[target.f].recursive) {
                if (!is_try) try self.noErrorUnion(target, node);
                const from = out.items.len;
                try self.callStmt(p, inner, target, out);
                for (out.items[from..]) |*v| if (v.path.status == .running) {
                    v.val = try self.coerce(v.val, want);
                };
                return;
            }
        }
        if (is_try) return self.fail(node, "`try` is only translated on calls to functions in this file", .{});
        try self.splitValue(p, node, want, out);
    }

    /// Whether the code at `node` itself may write a state variable.
    fn writesState(self: *Translator, node: Node) bool {
        const t = self.t;
        const first = t.firstToken(node);
        const last = t.lastToken(node);
        var i = first;
        while (i <= last) : (i += 1) {
            // `|*x|` and `&x` can write through a pointer.
            if (t.tokenTag(i) == .pipe and t.tokenTag(i + 1) == .asterisk) return true;
            if (t.tokenTag(i) != .identifier) continue;
            const n = t.tokenSlice(i);
            if (self.m.findVar(n) != null) {
                if (t.tokenTag(i - 1) == .ampersand) return true;
                const next = t.tokenTag(i + 1);
                switch (next) {
                    .equal, .plus_equal, .minus_equal, .asterisk_equal, .slash_equal, .percent_equal, .plus_percent_equal, .minus_percent_equal, .asterisk_percent_equal, .plus_pipe_equal, .minus_pipe_equal, .asterisk_pipe_equal, .l_bracket => return true,
                    // `x.f = v` or `x.method()`: say yes if it might write.
                    .period => {
                        var j = i + 1;
                        while (j <= last) : (j += 1) switch (t.tokenTag(j)) {
                            .semicolon, .l_brace, .r_brace => break,
                            .equal, .plus_equal, .minus_equal, .asterisk_equal, .slash_equal, .percent_equal, .plus_percent_equal, .minus_percent_equal, .asterisk_percent_equal, .plus_pipe_equal, .minus_pipe_equal, .asterisk_pipe_equal, .l_paren => return true,
                            else => {},
                        };
                    },
                    else => {},
                }
            }
        }
        return false;
    }

    /// A call in its own statement, or as the value of an assignment.
    fn callStmt(self: *Translator, p_in: Path, node: Node, target: Target, out: *std.ArrayList(Valued)) Error!void {
        var p = p_in;
        const fi = target.f;
        const own = self.m.fns[fi].params;
        const params = if (target.recv != null and own.len > 0) own[1..] else own;
        if (params.len == target.args.len and try self.hoist(p, node, target.args, params, .{ .call = target }, out)) return;
        var checks: Checks = .empty;
        const args = try self.callArgs(&p, target, node, &checks);
        try self.addChecks(&p, checks);
        try self.callWith(p, fi, args, node, out);
    }

    /// Numbers a recursive function is first called with, such as the `a`
    /// and `b` of `gcd(a, b)`: with one path for each value, how deep it
    /// goes is known.
    fn splitNumbers(self: *Translator, p: Path, fi: usize, args: []const Binding, node: Node, out: *std.ArrayList(Valued)) Error!bool {
        const i = self.canSplitNumbers(&p, fi, args) orelse return false;
        const b = learned(&p, args[i].val).?;
        var v = b.lo;
        while (v <= b.hi) : (v += 1) {
            var q = try p.clone(self.a);
            try q.conds.append(self.a, try self.print("({s} = {d})", .{ args[i].val.expr, v }));
            const with = try self.a.dupe(Binding, args);
            with[i].val = try self.intSym(v, args[i].val.ty);
            try self.callWith(q, fi, with, node, out);
        }
        return true;
    }

    /// The first argument to split, if the call is to be split.
    fn canSplitNumbers(self: *Translator, p: *const Path, fi: usize, args: []const Binding) ?usize {
        const max_values = 16;
        const max_calls = 256;
        if (!self.effects[fi].recursive or self.active[fi] > 0) return null;
        var calls: i128 = 1;
        var next: ?usize = null;
        for (args, 0..) |arg, i| {
            if (arg.alias != null or arg.slice != null or arg.val.int != null or arg.val.ty != .int) continue;
            const b = learned(p, arg.val) orelse continue;
            const n = b.hi - b.lo + 1;
            if (n < 2 or n > max_values) continue;
            calls *= n;
            if (next == null) next = i;
        }
        return if (calls > max_calls) null else next;
    }

    fn callWith(self: *Translator, p: Path, fi: usize, args_in: []const Binding, node: Node, out: *std.ArrayList(Valued)) Error!void {
        const f = self.m.fns[fi];
        const args = try self.settled(&p, args_in);
        if (try self.splitNumbers(p, fi, args, node, out)) return;
        // Several slices: split on the next one.
        for (args, 0..) |arg, i| if (arg.slice) |sl| if (sl.len.int == null) {
            var ways: std.ArrayList(Pointed) = .empty;
            try self.splitLength(p, arg, &ways);
            if (ways.items.len == 1) continue;
            for (ways.items) |w| {
                const with = try self.a.dupe(Binding, args);
                with[i] = w.b;
                try self.callWith(w.path, fi, with, node, out);
            }
            return;
        };
        const results = try self.runFunction(&p, fi, args, node);
        for (results.items) |r| {
            var q = r;
            var v = q.ret orelse Sym{ .expr = "<void>", .ty = .void };
            // `return 1` in a function that returns `?u8`, and a `u3`
            // returned as a `u5`: sums with it may be larger.
            if (f.ret == .optional or (f.ret == .int and (v.ty == .int or v.ty == .comptime_int))) v.ty = f.ret;
            switch (q.status) {
                .returned => q.status = .running,
                .errored => {}, // `try` passes the error up
                else => {},
            }
            q.ret = null;
            try out.append(self.a, .{ .path = q, .val = v });
        }
    }

    const Place = struct {
        root: []const u8,
        is_state: ?usize,
        local: usize = 0,
        writable: bool = true,
        /// The TLA+ selectors from the root to this place: `[i]` or `.f`.
        sel: []const []const u8,
        ty: Type,
        current: Sym,
    };

    fn place(self: *Translator, p: *Path, node: Node, checks: *Checks) Error!Place {
        const t = self.t;
        switch (t.nodeTag(node)) {
            .identifier => {
                const n = self.tok(node);
                if (localIndex(p, n)) |at| {
                    const b = p.locals.items[at];
                    if (b.slice != null) return self.fail(node, "a slice can't be changed in the translation, only its elements", .{});
                    const writable = if (b.alias) |al| al.writable else b.mutable;
                    if (!writable and !self.reading) return self.fail(node, "`{s}` is a constant", .{n});
                    if (b.alias) |al| return .{ .root = al.root, .is_state = al.is_state, .local = al.local, .writable = writable, .sel = al.sel, .ty = al.ty, .current = try self.aliasValue(p, al) };
                    return .{ .root = n, .is_state = null, .local = at, .writable = writable, .sel = &.{}, .ty = b.val.ty, .current = b.val };
                }
                if (self.m.findVar(n)) |i| return .{ .root = n, .is_state = i, .sel = &.{}, .ty = self.m.vars[i].ty, .current = p.state[i] };
                return self.fail(node, "can't assign to `{s}`", .{n});
            },
            .array_access => {
                const lhs_node, const idx_node = t.nodeData(node).node_and_node;
                if (try self.sliceOf(p, lhs_node, null, checks)) |sl| {
                    const idx = try self.expr(p, idx_node, usize_type, checks);
                    try self.indexCheck(idx, sl, checks, node);
                    if (sl.of == .value or (!sl.of.place.writable and !self.reading)) return self.fail(node, "can't assign to `{s}`: it is a constant", .{t.getNodeSource(node)});
                    const al = try self.elementAlias(sl.of.place, sl, idx, node);
                    return .{ .root = al.root, .is_state = al.is_state, .local = al.local, .writable = al.writable, .sel = al.sel, .ty = al.ty, .current = try self.aliasValue(p, al) };
                }
                const base = try self.place(p, lhs_node, checks);
                if (base.ty != .array) return self.fail(node, "only arrays can be indexed", .{});
                const idx = try self.expr(p, idx_node, .{ .int = .{ .signed = false, .bits = 64 } }, checks);
                try self.boundsCheck(idx, base.ty.array.len, checks, node);
                var sel: std.ArrayList([]const u8) = .empty;
                try sel.appendSlice(self.a, base.sel);
                try sel.append(self.a, try self.print("[{s}]", .{idx.expr}));
                return .{
                    .root = base.root,
                    .is_state = base.is_state,
                    .local = base.local,
                    .writable = base.writable,
                    .sel = sel.items,
                    .ty = base.ty.array.child.*,
                    .current = try self.select(base.current, try self.print("[{s}]", .{idx.expr}), base.ty.array.child.*),
                };
            },
            .field_access => {
                const lhs_node, const field_tok = t.nodeData(node).node_and_token;
                const field = t.tokenSlice(field_tok);
                const base = try self.place(p, lhs_node, checks);
                if (base.ty != .struct_type) return self.fail(node, "tla-zig can't assign to `{s}`", .{t.getNodeSource(node)});
                const st = self.m.structs[base.ty.struct_type];
                const f = st.field(field) orelse return self.fail(node, "struct `{s}` has no field `{s}`", .{ st.name, field });
                if (st.tag != null) {
                    try self.activeCheck(base.current, field, checks, node);
                    return self.payloadPlace(base, f.ty);
                }
                var sel: std.ArrayList([]const u8) = .empty;
                try sel.appendSlice(self.a, base.sel);
                try sel.append(self.a, try self.print(".{s}", .{try self.name(field)}));
                return .{
                    .root = base.root,
                    .is_state = base.is_state,
                    .local = base.local,
                    .writable = base.writable,
                    .sel = sel.items,
                    .ty = f.ty,
                    .current = try self.select(base.current, try self.print(".{s}", .{try self.name(field)}), f.ty),
                };
            },
            .grouped_expression => return self.place(p, t.nodeData(node).node_and_token[0], checks),
            // `x.?`: the same place, once it isn't null.
            .unwrap_optional => {
                var pl = try self.place(p, t.nodeData(node).node_and_token[0], checks);
                if (pl.ty != .optional) return self.fail(node, "`.?` needs an optional", .{});
                self.uses_null = true;
                try checks.append(self.a, try self.assertText(try self.print("{s} # NULL", .{pl.current.expr}), "attempt to use null value", node));
                pl.ty = pl.ty.optional.*;
                pl.current.ty = pl.ty;
                return pl;
            },
            .deref => return self.place(p, t.nodeData(node).node, checks),
            else => return self.fail(node, "tla-zig can't assign to `{s}`", .{t.getNodeSource(node)}),
        }
    }

    /// The payload of the union at `base`.
    fn payloadPlace(self: *Translator, base: Place, ty: Type) Error!Place {
        return .{
            .root = base.root,
            .is_state = base.is_state,
            .local = base.local,
            .writable = base.writable,
            .sel = try std.mem.concat(self.a, []const u8, &.{ base.sel, &.{"[2]"} }),
            .ty = ty,
            .current = try self.select(base.current, "[2]", ty),
        };
    }

    fn store(self: *Translator, p: *Path, pl: Place, v: Sym) !void {
        var val = v;
        val.ty = pl.ty;
        if (pl.sel.len > 0) {
            const root_val = if (pl.is_state) |i| p.state[i] else p.locals.items[pl.local].val;
            var inner = v;
            inner.ty = pl.ty;
            val = try self.updated(root_val, pl.sel, inner);
        }
        // `x.? = v` leaves `x` an optional.
        const root = if (pl.is_state) |i| &p.state[i] else &p.locals.items[pl.local].val;
        val.ty = root.ty;
        root.* = val;
    }

    fn assign(self: *Translator, p_in: Path, node: Node, out: *Paths) Error!void {
        const t = self.t;
        var p = p_in;
        const lhs_node, const rhs_node = t.nodeData(node).node_and_node;
        const tag = t.nodeTag(node);
        // `_ = expr;`
        if (tag == .assign and t.nodeTag(lhs_node) == .identifier and std.mem.eql(u8, self.tok(lhs_node), "_")) {
            var results: std.ArrayList(Valued) = .empty;
            try self.valueOf(p, rhs_node, null, &results);
            for (results.items) |r| try out.append(self.a, r.path);
            return;
        }
        var checks: Checks = .empty;
        const pl = try self.place(&p, lhs_node, &checks);
        try self.addChecks(&p, checks);
        if (tag == .assign) {
            var results: std.ArrayList(Valued) = .empty;
            try self.valueOf(p, rhs_node, pl.ty, &results);
            for (results.items) |*r| {
                if (r.path.status == .running) {
                    if (r.val.ty == .void) return self.fail(node, "`{s}` returns no value", .{t.getNodeSource(rhs_node)});
                    try self.store(&r.path, pl, r.val);
                }
                try out.append(self.a, r.path);
            }
            return;
        }
        const op: Ast.Node.Tag = switch (tag) {
            .assign_add => .add,
            .assign_sub => .sub,
            .assign_mul => .mul,
            .assign_div => .div,
            .assign_mod => .mod,
            .assign_add_wrap => .add_wrap,
            .assign_sub_wrap => .sub_wrap,
            .assign_mul_wrap => .mul_wrap,
            .assign_add_sat => .add_sat,
            .assign_sub_sat => .sub_sat,
            .assign_mul_sat => .mul_sat,
            else => unreachable,
        };
        var cur = pl.current;
        cur.ty = pl.ty;
        // Zig reads the left side first, so `cur` is from before a call.
        var results: std.ArrayList(Valued) = .empty;
        try self.splitValue(p, rhs_node, pl.ty, &results);
        for (results.items) |*r| {
            if (r.path.status == .running) {
                var c2: Checks = .empty;
                const v = try self.arithOp(op, cur, r.val, node, &c2);
                try self.addChecks(&r.path, c2);
                try self.store(&r.path, pl, v);
            }
            try out.append(self.a, r.path);
        }
    }

    fn switchNode(self: *Translator, p_in: Path, node: Node, mode: Mode, out: *Paths) Error!void {
        const t = self.t;
        const sw = t.fullSwitch(node).?;
        if (sw.label_token != null) return self.fail(node, "a labeled `switch` is not translated", .{});
        var results: std.ArrayList(Valued) = .empty;
        try self.splitValue(p_in, sw.ast.condition, null, &results);
        for (results.items) |r| {
            if (r.path.status == .running) try self.switchProngs(r.path, r.val, sw, mode, out) else try out.append(self.a, r.path);
        }
    }

    fn switchProngs(self: *Translator, p_in: Path, whole: Sym, sw: Ast.full.Switch, mode: Mode, out: *Paths) Error!void {
        const t = self.t;
        var p = p_in;
        const subject = if (self.unionTag(whole.ty) != null) try self.tagOf(whole) else whole;
        var taken: std.ArrayList([]const u8) = .empty;
        var else_case: ?Node = null;
        var else_capture: ?Binding = null;
        var cases: std.ArrayList(Node) = .empty;
        try cases.appendSlice(self.a, sw.ast.cases);
        // Zig only compiles a switch that covers every value. When a switch
        // over a number or a bool has no `else`, its last prong is what is
        // left after the others.
        var has_else = subject.ty == .enum_type or subject.ty == .error_value;
        for (cases.items) |c| {
            if (t.fullSwitchCase(c).?.ast.values.len == 0) has_else = true;
        }
        for (cases.items, 0..) |case_node, ci| {
            const case = t.fullSwitchCase(case_node).?;
            if (case.inline_token != null) return self.fail(case_node, "`inline` prongs are not translated", .{});
            var capture: ?Binding = null;
            if (case.payload_token) |pt| {
                const by_ptr = t.tokenTag(pt) == .asterisk;
                const n = t.tokenSlice(if (by_ptr) pt + 1 else pt);
                const val = try self.captured(whole, case.ast.values, case_node);
                capture = .{ .name = n, .val = val, .mutable = false };
                if (by_ptr) {
                    if (val.ty == .void) return self.fail(case_node, "this field has no value to point to", .{});
                    var c1: Checks = .empty;
                    const outer_reading = self.reading;
                    self.reading = true;
                    defer self.reading = outer_reading;
                    var pl = try self.place(&p, sw.ast.condition, &c1);
                    if (self.unionTag(whole.ty) != null and case.ast.values.len > 0) pl = try self.payloadPlace(pl, val.ty);
                    capture.?.alias = aliasOf(pl);
                }
            }
            if (case.ast.values.len == 0 or (!has_else and ci + 1 == cases.items.len)) {
                else_capture = capture;
                else_case = case.ast.target_expr;
                continue;
            }
            var q = try p.clone(self.a);
            var c2: Checks = .empty;
            const cond = try self.caseCond(&q, subject, case.ast.values, &c2);
            try self.addChecks(&q, c2);
            // A known tag, such as the error a call just returned, takes one
            // prong and no other.
            if (try self.knownCase(&q, subject, case.ast.values)) |yes| {
                if (yes) return self.branch(q, case.ast.target_expr, capture, mode, out);
                continue;
            }
            try q.conds.append(self.a, cond);
            try taken.append(self.a, cond);
            try self.branch(q, case.ast.target_expr, capture, mode, out);
        }
        if (else_case) |e| {
            var q = p;
            for (taken.items) |c| try q.conds.append(self.a, try self.print("~{s}", .{c}));
            try self.branch(q, e, else_capture, mode, out);
        }
        // Otherwise an exhaustive switch over an enum: nothing else can happen.
    }

    /// Whether `subject` is one of `values`, when it is a known tag.
    fn knownCase(self: *Translator, p: *Path, subject: Sym, values: []const Node) Error!?bool {
        if (!isTag(subject.expr)) return null;
        for (values) |v| {
            var checks: Checks = .empty;
            const x = try self.expr(p, v, subject.ty, &checks);
            if (!isTag(x.expr)) return null;
            if (std.mem.eql(u8, x.expr, subject.expr)) return true;
        }
        return false;
    }

    fn loopBody(self: *Translator, paths: Paths, body: Node, label: ?[]const u8, mode: Mode, done: *Paths) Error!Paths {
        try self.pushTarget(label, true, mode);
        defer _ = self.targets.pop();
        const after = try self.block(paths, body);
        var cont: Paths = .empty;
        for (after.items) |*q| {
            // `break :outer` and `continue :outer` go on to the outer loop.
            const mine = q.label == null or (label != null and std.mem.eql(u8, q.label.?, label.?));
            if ((q.status == .broke or q.status == .continued) and !mine) {
                try done.append(self.a, q.*);
                continue;
            }
            q.label = null;
            switch (q.status) {
                .running => try cont.append(self.a, q.*),
                .continued => {
                    q.status = .running;
                    try cont.append(self.a, q.*);
                },
                .broke => {
                    q.status = .running;
                    try done.append(self.a, q.*);
                },
                else => try done.append(self.a, q.*),
            }
        }
        return cont;
    }

    fn forLoop(self: *Translator, p_in: Path, node: Node, mode: Mode, out: *Paths) Error!void {
        const t = self.t;
        var p = p_in;
        const fl = t.fullFor(node).?;
        // Captures: `x` or `*x`.
        const Capture = struct { name: []const u8, by_ptr: bool };
        var captures: std.ArrayList(Capture) = .empty;
        var tk = fl.payload_token;
        while (true) : (tk += 1) switch (t.tokenTag(tk)) {
            .asterisk => {
                tk += 1;
                try captures.append(self.a, .{ .name = t.tokenSlice(tk), .by_ptr = true });
            },
            .identifier => try captures.append(self.a, .{ .name = t.tokenSlice(tk), .by_ptr = false }),
            .comma => {},
            else => break,
        };
        if (captures.items.len != fl.ast.inputs.len) return self.fail(node, "unexpected `for` captures", .{});
        const Input = union(enum) {
            range: Sym,
            slice: Slice,
        };
        var inputs: std.ArrayList(Input) = .empty;
        var len: ?Sym = null;
        var checks: Checks = .empty;
        for (fl.ast.inputs, captures.items) |in_node, cap| {
            var this_len: ?Sym = null;
            if (t.nodeTag(in_node) == .for_range) {
                const lo_node, const hi_opt = t.nodeData(in_node).node_and_opt_node;
                const lo = try self.expr(&p, lo_node, usize_type, &checks);
                if (hi_opt.unwrap()) |hi_node| {
                    const hi = try self.expr(&p, hi_node, usize_type, &checks);
                    this_len = try self.arithOp(.sub, hi, lo, in_node, &checks);
                }
                try inputs.append(self.a, .{ .range = lo });
            } else {
                const sl = try self.sliceOf(&p, in_node, null, &checks) orelse by_value: {
                    const arr = try self.expr(&p, in_node, null, &checks);
                    if (arr.ty != .array) return self.fail(in_node, "`for` is translated over arrays, slices of arrays and ranges", .{});
                    if (cap.by_ptr) return self.fail(in_node, "`|*x|` needs `&` before the array", .{});
                    break :by_value try self.allOf(.{ .value = arr });
                };
                this_len = sl.len;
                try inputs.append(self.a, .{ .slice = sl });
            }
            const n = this_len orelse continue;
            if (len) |first| {
                const same = first.int != null and n.int != null and first.int.? == n.int.?;
                if (!same) try checks.append(self.a, try self.assertText(try self.print("{s} = {s}", .{ first.expr, n.expr }), "for loop over objects with non-equal lengths", node));
                // A known length ends the loop soonest.
                if (n.int != null) len = n;
            } else len = n;
        }
        try self.addChecks(&p, checks);
        const n = len orelse return self.fail(node, "a `for` loop needs a bounded input", .{});
        const saved = p.locals.items.len;
        const from = out.items.len;
        const label = if (fl.label_token) |lt| t.tokenSlice(lt) else null;
        var cur = try self.single(p);
        var exits: Paths = .empty;
        var i: usize = 0;
        while (cur.items.len > 0) : (i += 1) {
            const at: i128 = @intCast(i);
            var entering: Paths = .empty;
            for (cur.items) |*q| {
                q.locals.shrinkRetainingCapacity(saved);
                const dead = failed(q) or for (inputs.items) |in| {
                    // `xs[lo + 3]` in an array of 3 can't have passed its
                    // check, so no path gets here.
                    const start = switch (in) {
                        .range => |lo| lo,
                        .slice => |sl| sl.start,
                    };
                    if (learned(q, start)) |b| if (b.lo > b.hi) break true;
                } else false;
                if (dead) {
                    q.status = .panicked;
                    try out.append(self.a, q.*);
                    continue;
                }
                const more = if (learned(q, n)) |b| alwaysCompares(.greater_than, b, .{ .lo = at, .hi = at }) else null;
                if (more orelse true) {
                    var stay = if (more == null) try q.clone(self.a) else q.*;
                    if (more == null) try stay.conds.append(self.a, try self.print("({s} > {d})", .{ n.expr, i }));
                    try entering.append(self.a, stay);
                }
                if (!(more orelse false)) {
                    if (more == null) try q.conds.append(self.a, try self.print("~(({s} > {d}))", .{ n.expr, i }));
                    try exits.append(self.a, q.*);
                }
            }
            if (entering.items.len == 0) break;
            if (n.int == null and i >= max_loop_unroll) {
                try self.unrolledTooFar(entering, node, out);
                break;
            }
            for (entering.items) |*q| for (inputs.items, captures.items) |in, cap| {
                if (std.mem.eql(u8, cap.name, "_")) continue;
                var b: Binding = .{ .name = cap.name, .val = undefined, .mutable = false };
                switch (in) {
                    .range => |lo| b.val = try self.plus(lo, at, node),
                    .slice => |sl| {
                        const idx = try self.intSym(at, usize_type);
                        b.val = try self.element(q, sl, idx, node);
                        if (cap.by_ptr and sl.of == .place) b.alias = try self.elementAlias(sl.of.place, sl, idx, node);
                    },
                }
                try q.locals.append(self.a, b);
            };
            cur = try self.loopBody(entering, fl.ast.then_expr, label, mode, out);
        }
        for (out.items[from..]) |*q| q.locals.shrinkRetainingCapacity(@min(saved, q.locals.items.len));
        try self.loopElse(exits, fl.ast.else_expr, mode, out);
    }

    /// Whether a check on this path is known to fail: nothing runs after it.
    fn failed(p: *const Path) bool {
        for (p.conds.items) |c| if (std.mem.startsWith(u8, c, "Assert(FALSE,")) return true;
        return false;
    }

    /// `s + n`, for a sum that is known to fit.
    fn plus(self: *Translator, s: Sym, n: i128, node: Node) !Sym {
        var fits: Checks = .empty;
        return self.arithOp(.add, s, try self.intSym(n, .comptime_int), node, &fits);
    }

    fn unrolledTooFar(self: *Translator, paths: Paths, node: Node, out: *Paths) !void {
        for (paths.items) |*q| {
            try q.conds.append(self.a, try self.assertText("FALSE", "tla-zig: this loop ran more times than the TLA+ translation unrolls; check with --engine native", node));
            q.status = .panicked;
            try out.append(self.a, q.*);
        }
    }

    /// The array behind `&xs` or `xs[a..b]`.
    fn elementsOf(self: *Translator, p: *Path, node: Node, child: ?Type, checks: *Checks) Error!Elements {
        const saved = self.diag.*;
        var c1: Checks = .empty;
        if (self.placeToRead(p, node, &c1)) |al| {
            if (al.ty != .array) return self.fail(node, "tla-zig only translates slices of arrays", .{});
            try checks.appendSlice(self.a, c1.items);
            return .{ .place = al };
        } else |err| {
            if (err != error.Unsupported) return err;
            self.diag.* = saved;
        }
        // `&.{ 1, 2 }` for a `[]const u8`.
        var buf: [2]Node = undefined;
        var want: ?Type = null;
        if (child) |c| if (self.t.fullArrayInit(&buf, node)) |ai| {
            const of = try self.a.create(Type);
            of.* = c;
            want = .{ .array = .{ .len = ai.ast.elements.len, .child = of } };
        };
        const v = try self.expr(p, node, want, checks);
        if (v.ty != .array) return self.fail(node, "tla-zig only translates slices of arrays", .{});
        return .{ .value = v };
    }

    /// `xs[start..end]` stays inside an array of `size`.
    fn sliceCheck(self: *Translator, p: *Path, start: Sym, end: Sym, size: Sym, checks: *Checks, node: Node) !void {
        if (size.int) |n| {
            const fits = if (learned(p, end)) |b| alwaysCompares(.less_or_equal, b, .{ .lo = n, .hi = n }) else null;
            if (fits != true) {
                const cond = if (fits == false) "FALSE" else try self.print("{s} <= {d}", .{ end.expr, n });
                try checks.append(self.a, try self.assertText(cond, "index out of bounds", node));
            }
        } else if (!std.mem.eql(u8, end.expr, size.expr)) {
            try checks.append(self.a, try self.assertText(try self.print("{s} <= {s} /\\ {s} <= {d}", .{ end.expr, size.expr, end.expr, boundsOf(size).?.hi }), "index out of bounds", node));
        }
        if (start.int != null and start.int.? == 0) return;
        if (start.int != null and end.int != null and start.int.? <= end.int.?) return;
        try checks.append(self.a, try self.assertText(try self.print("{s} <= {s}", .{ start.expr, end.expr }), "start index is larger than end index", node));
    }

    fn whileLoop(self: *Translator, p: Path, node: Node, mode: Mode, out: *Paths) Error!void {
        const t = self.t;
        const wl = t.fullWhile(node).?;
        if (wl.payload_token != null and wl.error_token != null) return self.fail(node, "`while` on an error union is not translated", .{});
        const want: ?Type = if (wl.payload_token == null) .bool else null;
        const saved = p.locals.items.len;
        const from = out.items.len;
        // Paths that leave because the condition is false run the `else`.
        var exits: Paths = .empty;
        var cur = try self.single(p);
        var iterations: usize = 0;
        while (cur.items.len > 0) : (iterations += 1) {
            var entering: Paths = .empty;
            for (cur.items) |q| {
                var conds: std.ArrayList(Valued) = .empty;
                try self.splitValue(q, wl.ast.cond_expr, want, &conds);
                for (conds.items) |*x| {
                    if (x.path.status == .running and (x.path.impossible or failed(&x.path))) x.path.status = .panicked;
                    if (x.path.status != .running) {
                        try out.append(self.a, x.path);
                        continue;
                    }
                    const c = if (wl.payload_token != null) try self.notNull(x.val, node) else x.val;
                    if (c.boolean orelse true) {
                        var stay = if (c.boolean == null) try x.path.clone(self.a) else x.path;
                        if (c.boolean == null) try stay.conds.append(self.a, c.expr);
                        if (wl.payload_token) |pt| try stay.locals.append(self.a, try self.optionalCapture(&stay, x.val, pt, wl.ast.cond_expr));
                        try entering.append(self.a, stay);
                    }
                    if (!(c.boolean orelse false)) {
                        if (c.boolean == null) try x.path.conds.append(self.a, try self.print("~({s})", .{c.expr}));
                        try exits.append(self.a, x.path);
                    }
                }
            }
            if (entering.items.len == 0) break;
            if (iterations >= max_loop_unroll) {
                try self.unrolledTooFar(entering, node, out);
                break;
            }
            cur = try self.loopBody(entering, wl.ast.then_expr, if (wl.label_token) |tk| t.tokenSlice(tk) else null, mode, out);
            if (wl.ast.cont_expr.unwrap()) |ce| cur = try self.stmt(cur, ce);
            for (cur.items) |*q| q.locals.shrinkRetainingCapacity(saved);
        }
        for (out.items[from..]) |*q| q.locals.shrinkRetainingCapacity(@min(saved, q.locals.items.len));
        try self.loopElse(exits, wl.ast.else_expr, mode, out);
    }

    /// What follows a loop that ended without `break`.
    fn loopElse(self: *Translator, paths: Paths, else_expr: Ast.Node.OptionalIndex, mode: Mode, out: *Paths) Error!void {
        for (paths.items) |*q| {
            if (else_expr.unwrap()) |e| {
                try self.branch(q.*, e, null, mode, out);
            } else {
                q.val = .{ .expr = "<void>", .ty = .void };
                try out.append(self.a, q.*);
            }
        }
    }

    // -- the module -------------------------------------------------------------------

    fn initialState(self: *Translator) ![]Sym {
        const st = try self.a.alloc(Sym, self.m.vars.len);
        for (self.m.vars, 0..) |v, i| st[i] = .{ .expr = try self.name(v.name), .ty = v.ty };
        return st;
    }

    fn pathText(self: *Translator, q: Path, primed: bool) ![]const u8 {
        var parts: std.ArrayList([]const u8) = .empty;
        outer: for (q.conds.items, 0..) |c, ci| {
            for (q.conds.items[0..ci]) |prev| if (std.mem.eql(u8, prev, c)) continue :outer;
            try parts.append(self.a, try self.print("({s})", .{c}));
        }
        if (q.status == .panicked) {
            if (primed) try parts.append(self.a, "UNCHANGED vars");
        } else {
            for (self.m.vars, 0..) |v, i| {
                try parts.append(self.a, try self.print("({s}{s} = {s})", .{ try self.name(v.name), if (primed) "'" else "", q.state[i].expr }));
            }
        }
        if (parts.items.len == 0) return "TRUE";
        return std.mem.join(self.a, " /\\ ", parts.items);
    }

    fn unchanged(self: *Translator, q: Path) bool {
        if (q.status == .panicked) return false;
        // Its checks still have to run: a read can be out of bounds.
        for (q.conds.items) |c| if (mayFail(c)) return false;
        for (self.m.vars, 0..) |v, i| {
            const n = self.name(v.name) catch return false;
            if (!std.mem.eql(u8, n, q.state[i].expr)) return false;
        }
        return true;
    }

    fn disjunction(self: *Translator, paths: []const Path, primed: bool, indent: []const u8) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(self.a, "FALSE");
        for (paths) |q| {
            if (q.impossible) continue;
            // A path that leaves every variable as it was is not a step.
            if (primed and self.unchanged(q)) continue;
            try out.appendSlice(self.a, try self.print("\n{s}\\/ ({s})", .{ indent, try self.pathText(q, primed) }));
        }
        return out.items;
    }

    fn paramList(self: *Translator, f: model.Function) ![]const u8 {
        var names: std.ArrayList([]const u8) = .empty;
        for (f.params) |param| try names.append(self.a, try self.name(param.name));
        return std.mem.join(self.a, ", ", names.items);
    }

    fn boundList(self: *Translator, f: model.Function) ![]const u8 {
        var parts: std.ArrayList([]const u8) = .empty;
        for (f.params) |param| try parts.append(self.a, try self.print("{s} \\in {s}", .{ try self.name(param.name), try self.domainText(param.ty) }));
        return std.mem.join(self.a, ", ", parts.items);
    }

    fn callText(self: *Translator, f: model.Function) ![]const u8 {
        if (f.params.len == 0) return self.name(f.name);
        return self.print("{s}({s})", .{ try self.name(f.name), try self.paramList(f) });
    }

    fn quantified(self: *Translator, f: model.Function, body: []const u8, q: []const u8) ![]const u8 {
        if (f.params.len == 0) return body;
        return self.print("({s} {s}: {s})", .{ q, try self.boundList(f), body });
    }

    fn begin(self: *Translator, fi: usize) void {
        self.root = fi;
        self.attempt = attempts[self.choices[fi]];
        self.budget.begin(self.effects[fi].uses_recursion);
    }

    fn predicate(self: *Translator, fi: usize) ![]const u8 {
        self.begin(fi);
        const st = try self.initialState();
        var start: Path = .{ .state = st };
        var checks: Checks = .empty;
        const node = self.m.fns[fi].node;
        const s = try self.foldCall(&start, fi, &.{}, node, &checks);
        return s.expr;
    }

    pub fn module(self: *Translator, module_name: []const u8) !Output {
        const m = self.m;
        var b: std.ArrayList(u8) = .empty;
        const w = struct {
            fn line(tr: *Translator, buf: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) !void {
                try buf.appendSlice(tr.a, try tr.print(fmt, args));
                try buf.append(tr.a, '\n');
            }
        };

        // Translate everything first: uses_null is only known afterwards.
        var var_names: std.ArrayList([]const u8) = .empty;
        for (m.vars) |v| try var_names.append(self.a, try self.name(v.name));

        // Init
        var init_text: []const u8 = undefined;
        {
            const st = try self.a.alloc(Sym, m.vars.len);
            var binders: std.ArrayList([]const u8) = .empty;
            for (m.vars, 0..) |v, i| {
                if (v.init) |init_node| {
                    var empty: Path = .{ .state = &.{} };
                    var checks: Checks = .empty;
                    st[i] = try self.expr(&empty, init_node, v.ty, &checks);
                    if (checks.items.len > 0) return self.fail(init_node, "the starting value of `{s}` must be a plain value", .{v.name});
                } else {
                    const bound = try self.print("init_{s}", .{v.name});
                    try binders.append(self.a, try self.print("{s} \\in {s}", .{ bound, try self.domainText(v.ty) }));
                    st[i] = .{ .expr = bound, .ty = v.ty };
                }
            }
            var paths: Paths = .empty;
            if (m.init_fn) |fi| {
                const f = m.fns[fi];
                self.begin(fi);
                const start: Path = .{ .state = st };
                const results = try self.runFunction(&start, fi, try self.ownArgs(f), f.node);
                for (results.items) |q| {
                    if (q.status == .errored) continue;
                    try paths.append(self.a, q);
                }
                for (f.params) |param| try binders.append(self.a, try self.print("{s} \\in {s}", .{ try self.name(param.name), try self.domainText(param.ty) }));
            } else {
                try paths.append(self.a, .{ .state = st });
            }
            const body = try self.disjunction(paths.items, false, "    ");
            init_text = if (binders.items.len > 0)
                try self.print("\\E {s}:\n    {s}", .{ try std.mem.join(self.a, ", ", binders.items), body })
            else
                body;
        }

        // Actions
        var action_defs: std.ArrayList([]const u8) = .empty;
        var maybe_rules: std.ArrayList(usize) = .empty;
        for (m.actions) |fi| {
            const f = m.fns[fi];
            errdefer if (self.diag.line == 0) {
                self.diag.line = m.line(f.node);
            };
            self.begin(fi);
            const start: Path = .{ .state = try self.initialState() };
            const results = self.runFunction(&start, fi, try self.ownArgs(f), f.node) catch |err| {
                // Such a function may be a helper that happens to be `pub`.
                if (err == error.Unsupported and f.ret != .void)
                    self.diag.message = try self.print("{s}; if `{s}` is not an action, remove its `pub` or list it in tla_config.ignore", .{ self.diag.message, f.name });
                return err;
            };
            const only_reads = outer: for (results.items) |q| {
                for (q.state, start.state) |x, y| if (!std.mem.eql(u8, x.expr, y.expr)) break :outer false;
            } else true;
            if (f.ret == .bool and only_reads) try maybe_rules.append(self.a, fi);
            const head = try self.callText(f);
            try action_defs.append(self.a, try self.print(
                "\\* {s}:{d}\n{s} ==\n  /\\ {s}\n  /\\ vars' # vars\n",
                .{ self.file, m.line(f.node), head, try self.disjunction(results.items, true, "       ") },
            ));
        }

        // Rules
        var rule_defs: std.ArrayList([]const u8) = .empty;
        for (m.fns, 0..) |f, fi| {
            if (!f.is_pub or !model.isRule(f)) continue;
            try rule_defs.append(self.a, try self.print("{s} == {s}\n", .{ try self.name(f.name), try self.predicate(fi) }));
        }

        self.root = null;

        // Header
        try w.line(self, &b, "---- MODULE {s} ----", .{module_name});
        try w.line(self, &b, "\\* Translated from {s} by tla-zig. Do not edit: run tla-zig again.", .{self.file});
        try w.line(self, &b, "EXTENDS Integers, TLC", .{});
        if (self.uses_null) try w.line(self, &b, "CONSTANT NULL", .{});
        if (m.vars.len > 0) {
            try w.line(self, &b, "VARIABLES {s}", .{try std.mem.join(self.a, ", ", var_names.items)});
        }
        try w.line(self, &b, "vars == <<{s}>>", .{try std.mem.join(self.a, ", ", var_names.items)});
        try w.line(self, &b, "", .{});
        try w.line(self, &b, "Init ==\n  {s}\n", .{init_text});
        for (action_defs.items) |d| try w.line(self, &b, "{s}", .{d});

        // Next
        try b.appendSlice(self.a, "Next ==\n  FALSE");
        for (m.actions) |fi| {
            const f = m.fns[fi];
            try b.appendSlice(self.a, try self.print("\n  \\/ {s}", .{try self.quantified(f, try self.callText(f), "\\E")}));
        }
        try b.appendSlice(self.a, "\n\n");

        // Fairness and spec
        var fairness: std.ArrayList([]const u8) = .empty;
        for (m.actions) |fi| {
            const f = m.fns[fi];
            const strong = contains(m.config.strong_fair, f.name);
            if (!strong and !contains(m.config.fair, f.name)) continue;
            const wf = try self.print("{s}_vars({s})", .{ if (strong) "SF" else "WF", try self.callText(f) });
            try fairness.append(self.a, try self.quantified(f, wf, "\\A"));
        }
        try b.appendSlice(self.a, "Spec == Init /\\ [][Next]_vars");
        for (fairness.items) |fz| try b.appendSlice(self.a, try self.print("\n  /\\ {s}", .{fz}));
        try b.appendSlice(self.a, "\n\n");

        for (rule_defs.items) |d| try w.line(self, &b, "{s}", .{d});

        // Properties
        var prop_names: std.ArrayList([]const u8) = .empty;
        for (m.config.properties) |prop| {
            const pn = try self.name(prop.p);
            const pname = try self.print("prop_{s}{s}{s}", .{ @tagName(prop.kind), "_", prop.p });
            const formula = switch (prop.kind) {
                .eventually => try self.print("<>{s}", .{pn}),
                .always_eventually => try self.print("[]<>{s}", .{pn}),
                .eventually_always => try self.print("<>[]{s}", .{pn}),
                .leads_to => try self.print("{s} ~> {s}", .{ pn, try self.name(prop.q) }),
            };
            try w.line(self, &b, "{s} == {s}", .{ pname, formula });
            try prop_names.append(self.a, pname);
        }
        try w.line(self, &b, "====", .{});

        // Config
        var c: std.ArrayList(u8) = .empty;
        if (m.config.properties.len > 0) {
            try w.line(self, &c, "SPECIFICATION Spec", .{});
        } else {
            try w.line(self, &c, "INIT Init", .{});
            try w.line(self, &c, "NEXT Next", .{});
        }
        if (self.uses_null) try w.line(self, &c, "CONSTANT NULL = NULL", .{});
        for (m.invariants) |fi| try w.line(self, &c, "INVARIANT {s}", .{try self.name(m.fns[fi].name)});
        for (m.config.constraints) |n| try w.line(self, &c, "CONSTRAINT {s}", .{try self.name(n)});
        for (prop_names.items) |n| try w.line(self, &c, "PROPERTY {s}", .{n});
        try w.line(self, &c, "CHECK_DEADLOCK FALSE", .{});

        // TLC takes minutes to read a file larger than this, or fails.
        if (b.items.len > max_module) {
            self.too_large = true;
            self.diag.message = "this code is too large to write out as TLA+";
            return error.Unsupported;
        }
        return .{ .module_name = module_name, .tla = b.items, .cfg = c.items, .maybe_rules = maybe_rules.items };
    }
};

/// Whether evaluating TLA+ expression `e` can fail: a function applied
/// outside its domain, an `Assert`, a division.
fn mayFail(e: []const u8) bool {
    return std.mem.indexOfAny(u8, e, "[%") != null or std.mem.indexOf(u8, e, "Assert(") != null or
        std.mem.indexOf(u8, e, "\\div") != null;
}

/// Whether `e` is `~(x)`.
fn isNot(e: []const u8, x: []const u8) bool {
    return e.len == x.len + 3 and std.mem.startsWith(u8, e, "~(") and std.mem.eql(u8, e[2 .. e.len - 1], x);
}

/// Whether `e` is one string, the name of an enum field or an error.
fn isTag(e: []const u8) bool {
    return e.len > 1 and e[0] == '"' and std.mem.indexOfScalarPos(u8, e, 1, '"') == e.len - 1;
}

fn contains(list: []const []const u8, n: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, n)) return true;
    return false;
}

/// Resolves type expressions inside function bodies (`@as(u8, x)`,
/// `var i: u8 = 0`), using the model's enums and constants.
const TypeReader = struct {
    tr: *Translator,
    diag: *model.Diagnostic,
    depth: u8 = 0,

    fn resolve(r: *TypeReader, node: Node) Error!Type {
        const tr = r.tr;
        const t = tr.t;
        // Written in place, like `struct { owner: u2 }`.
        for (tr.m.structs, 0..) |x, i| if (x.node == node and x.ok) return .{ .struct_type = i };
        for (tr.m.enums, 0..) |e, i| if (e.node == node) return .{ .enum_type = i };
        if (model.tagOfArg(t, node)) |arg| {
            const e = tr.unionTag(try r.resolve(arg)) orelse return tr.fail(node, "std.meta.Tag needs a tagged union", .{});
            return .{ .enum_type = e };
        }
        switch (t.nodeTag(node)) {
            .identifier => {
                const n = t.tokenSlice(t.nodeMainToken(node));
                if (std.mem.eql(u8, n, "bool")) return .bool;
                if (std.mem.eql(u8, n, "void")) return .void;
                if (std.mem.eql(u8, n, "comptime_int")) return .comptime_int;
                if (std.mem.eql(u8, n, "usize")) return .{ .int = .{ .signed = false, .bits = 64 } };
                if (std.mem.eql(u8, n, "isize")) return .{ .int = .{ .signed = true, .bits = 64 } };
                if (n.len >= 2 and (n[0] == 'u' or n[0] == 'i')) {
                    if (std.fmt.parseInt(u16, n[1..], 10)) |bits| return .{ .int = .{ .signed = n[0] == 'i', .bits = bits } } else |_| {}
                }
                if (tr.m.findEnum(n)) |e| return .{ .enum_type = e };
                if (tr.this) |x| for (tr.m.structs[x].self_names) |sn| if (std.mem.eql(u8, sn, n)) return .{ .struct_type = x };
                if (tr.m.findConst(n)) |c| if (r.depth < 8) {
                    r.depth += 1;
                    defer r.depth -= 1;
                    return r.resolve(c.node);
                };
                if (tr.m.findStruct(n)) |x| {
                    if (!tr.m.structs[x].ok) return tr.fail(node, "the translation can't handle `{s}` yet: {s}", .{ n, tr.m.structs[x].why });
                    return .{ .struct_type = x };
                }
                return tr.fail(node, "unknown type `{s}`", .{n});
            },
            .optional_type => {
                const child = try tr.a.create(Type);
                child.* = try r.resolve(t.nodeData(node).node);
                if (child.* == .optional) return tr.fail(node, "an optional of an optional is not translated", .{});
                return .{ .optional = child };
            },
            .array_type => {
                const at = t.arrayType(node);
                const child = try tr.a.create(Type);
                child.* = try r.resolve(at.ast.elem_type);
                var empty: Path = .{ .state = &.{} };
                var checks: Checks = .empty;
                const n = try tr.expr(&empty, at.ast.elem_count, null, &checks);
                const len = n.int orelse return tr.fail(node, "array length must be a constant", .{});
                return .{ .array = .{ .len = @intCast(len), .child = child } };
            },
            .builtin_call_two => {
                if (tr.this) |x| if (std.mem.eql(u8, t.tokenSlice(t.nodeMainToken(node)), "@This")) return .{ .struct_type = x };
                return tr.fail(node, "tla-zig can't translate the type `{s}`", .{t.getNodeSource(node)});
            },
            else => return tr.fail(node, "tla-zig can't translate the type `{s}`", .{t.getNodeSource(node)}),
        }
    }
};

fn structWhy(m: *const Model, a: Allocator, name: []const u8) ![]const u8 {
    const x = m.findStruct(name) orelse return "";
    return std.fmt.allocPrint(a, ": {s}", .{m.structs[x].why});
}

pub fn translate(a: Allocator, m: *const Model, file: []const u8, module_name: []const u8, diag: *Diagnostic) Error!Output {
    const choices = try a.alloc(usize, m.fns.len);
    @memset(choices, 0);
    const first = try a.alloc(?Diagnostic, m.fns.len);
    @memset(first, null);
    while (true) {
        var budget: Budget = .{ .from = .init(if (@import("builtin").cpu.arch.isWasm()) std.heap.wasm_allocator else std.heap.page_allocator) };
        defer budget.from.deinit();
        var d: Diagnostic = .{};
        var tr: Translator = .{ .a = budget.allocator(), .m = m, .t = m.tree, .file = file, .diag = &d, .choices = choices, .budget = &budget };
        try tr.findEffects();
        if (translateWith(&tr, module_name)) |o| return .{
            .module_name = try a.dupe(u8, o.module_name),
            .tla = try a.dupe(u8, o.tla),
            .cfg = try a.dupe(u8, o.cfg),
            .maybe_rules = try a.dupe(usize, o.maybe_rules),
        } else |err| {
            if (err == error.OutOfMemory) {
                if (!budget.spent) return err;
                tr.too_large = true;
                d.message = "this code is too large to write out as TLA+";
            }
            d.message = try a.dupe(u8, d.message);
            var again = false;
            // Only the module as a whole is too large: write less of each.
            for (choices, first, tr.effects, 0..) |*choice, *why, e, fi| {
                if (tr.root) |r| if (r != fi) continue;
                // What stops the first attempt says the most.
                if (why.* == null) why.* = d;
                if (!e.uses_recursion or choice.* + 1 == attempts.len) continue;
                if (!tr.too_large and !attempts[choice.*].fold) continue;
                choice.* += 1;
                again = true;
            }
            if (again) continue;
            diag.* = if (tr.root) |r| first[r].? else d;
            return error.Unsupported;
        }
    }
}

/// The memory of one translation, freed after it. It ends at `max_memory`,
/// and earlier for a function there is another way to translate.
const Budget = struct {
    from: std.heap.ArenaAllocator,
    left: usize = max_memory,
    here: usize = max_memory,
    spent: bool = false,

    fn allocator(b: *Budget) Allocator {
        return .{ .ptr = b, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn begin(b: *Budget, recursive: bool) void {
        b.here = if (recursive) max_memory_recursive else max_memory;
    }

    fn take(b: *Budget, n: usize) bool {
        if (n > b.left or n > b.here) {
            b.spent = true;
            return false;
        }
        b.left -= n;
        b.here -= n;
        return true;
    }

    fn alloc(ctx: *anyopaque, len: usize, al: std.mem.Alignment, ra: usize) ?[*]u8 {
        const b: *Budget = @ptrCast(@alignCast(ctx));
        return if (b.take(len)) b.from.allocator().rawAlloc(len, al, ra) else null;
    }

    fn resize(ctx: *anyopaque, m: []u8, al: std.mem.Alignment, len: usize, ra: usize) bool {
        const b: *Budget = @ptrCast(@alignCast(ctx));
        if (len > m.len and !b.take(len - m.len)) return false;
        return b.from.allocator().rawResize(m, al, len, ra);
    }

    fn remap(ctx: *anyopaque, m: []u8, al: std.mem.Alignment, len: usize, ra: usize) ?[*]u8 {
        return if (resize(ctx, m, al, len, ra)) m.ptr else null;
    }

    fn free(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize) void {}
};

fn translateWith(tr: *Translator, module_name: []const u8) Error!Output {
    const m = tr.m;
    for (m.vars) |v| if (v.ty == .native_only)
        return tr.fail(v.node, "the translation can't handle state of type `{s}` yet", .{v.ty.native_only});
    for (m.actions) |i| for (m.fns[i].params) |p| if (p.ty == .native_only or p.ptr != .none)
        return tr.fail(m.fns[i].node, "the translation can't handle parameters of type `{s}{s}` yet", .{ p.ptr.text(), if (p.ty == .native_only) p.ty.native_only else "T" });
    return tr.module(module_name);
}
