//! Reads a model file with the Zig parser (`std.zig.Ast`) and finds what
//! tla-zig checks: the state (`pub var`), the actions, the rules and the
//! `tla_config` declaration. The rules for what counts as what are the same
//! ones the native engine applies with comptime reflection.

const std = @import("std");
const Ast = std.zig.Ast;
const Allocator = std.mem.Allocator;

pub const Type = union(enum) {
    bool,
    int: Int,
    comptime_int,
    enum_type: usize,
    optional: *const Type,
    array: Array,
    void,
    /// `!void`, `E!void`
    error_void,
    /// A type the translation can't name; only fine where its value is unused.
    unknown,
    /// A type only the native engine checks, such as a struct or a type
    /// from another file; holds the type's source text.
    native_only: []const u8,

    pub const Int = struct { signed: bool, bits: u16 };
    pub const Array = struct { len: usize, child: *const Type };

    pub fn eql(a: Type, b: Type) bool {
        return switch (a) {
            .bool, .comptime_int, .void, .error_void, .unknown => std.meta.activeTag(a) == std.meta.activeTag(b),
            .native_only => |n| b == .native_only and std.mem.eql(u8, n, b.native_only),
            .int => |i| b == .int and b.int.signed == i.signed and b.int.bits == i.bits,
            .enum_type => |e| b == .enum_type and b.enum_type == e,
            .optional => |o| b == .optional and o.eql(b.optional.*),
            .array => |x| b == .array and b.array.len == x.len and x.child.eql(b.array.child.*),
        };
    }

    pub fn isInt(t: Type) bool {
        return t == .int or t == .comptime_int;
    }
};

pub const Enum = struct {
    name: []const u8,
    fields: []const []const u8,
    /// The integer value of each field, as `@intFromEnum` gives it.
    values: []const i128,
};

pub const Const = struct {
    name: []const u8,
    node: Ast.Node.Index,
    ty: ?Ast.Node.Index,
};

pub const StateVar = struct {
    name: []const u8,
    ty: Type,
    /// `null` when declared `= undefined`: every value of the type is tried.
    init: ?Ast.Node.Index,
    node: Ast.Node.Index,
};

pub const Param = struct {
    name: []const u8,
    ty: Type,
};

pub const Function = struct {
    name: []const u8,
    is_pub: bool,
    params: []const Param,
    ret: Type,
    body: Ast.Node.Index,
    node: Ast.Node.Index,
};

pub const PropertyKind = enum { eventually, always_eventually, eventually_always, leads_to };

pub const Property = struct {
    kind: PropertyKind,
    p: []const u8,
    q: []const u8 = "",
};

pub const Config = struct {
    constraints: []const []const u8 = &.{},
    fair: []const []const u8 = &.{},
    strong_fair: []const []const u8 = &.{},
    ignore: []const []const u8 = &.{},
    properties: []const Property = &.{},
};

pub const Model = struct {
    tree: *const Ast,
    path: []const u8,
    enums: []const Enum,
    consts: []const Const,
    vars: []const StateVar,
    fns: []const Function,
    config: Config,
    /// Indices into `fns`.
    actions: []const usize,
    invariants: []const usize,
    init_fn: ?usize,

    pub fn findFn(m: *const Model, name: []const u8) ?usize {
        for (m.fns, 0..) |f, i| if (std.mem.eql(u8, f.name, name)) return i;
        return null;
    }

    pub fn findVar(m: *const Model, name: []const u8) ?usize {
        for (m.vars, 0..) |v, i| if (std.mem.eql(u8, v.name, name)) return i;
        return null;
    }

    pub fn findEnum(m: *const Model, name: []const u8) ?usize {
        for (m.enums, 0..) |e, i| if (std.mem.eql(u8, e.name, name)) return i;
        return null;
    }

    pub fn findConst(m: *const Model, name: []const u8) ?Const {
        for (m.consts) |c| if (std.mem.eql(u8, c.name, name)) return c;
        return null;
    }

    pub fn line(m: *const Model, node: Ast.Node.Index) usize {
        return m.tree.tokenLocation(0, m.tree.firstToken(node)).line + 1;
    }

    pub fn anyVars(m: *const Model, a: Allocator) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        for (m.vars) |v| if (v.init == null) try out.append(a, v.name);
        return out.items;
    }
};

pub const Diagnostic = struct {
    line: usize = 0,
    message: []const u8 = "",
};

pub const Error = error{ ModelError, OutOfMemory };

const Reader = struct {
    a: Allocator,
    tree: *const Ast,
    diag: *Diagnostic,
    enums: std.ArrayList(Enum) = .empty,
    consts: std.ArrayList(Const) = .empty,

    fn fail(r: *Reader, node: Ast.Node.Index, comptime fmt: []const u8, args: anytype) Error {
        r.diag.line = r.tree.tokenLocation(0, r.tree.firstToken(node)).line + 1;
        r.diag.message = try std.fmt.allocPrint(r.a, fmt, args);
        return error.ModelError;
    }

    fn slice(r: *Reader, node: Ast.Node.Index) []const u8 {
        return r.tree.getNodeSource(node);
    }

    fn constInt(r: *Reader, node: Ast.Node.Index) Error!usize {
        const t = r.tree;
        switch (t.nodeTag(node)) {
            .number_literal => {
                return std.fmt.parseInt(usize, t.tokenSlice(t.nodeMainToken(node)), 0) catch
                    r.fail(node, "expected a whole number", .{});
            },
            .identifier => {
                const name = t.tokenSlice(t.nodeMainToken(node));
                for (r.consts.items) |c| {
                    if (std.mem.eql(u8, c.name, name)) return r.constInt(c.node);
                }
                return r.fail(node, "`{s}` is not a constant tla-zig knows", .{name});
            },
            else => return r.fail(node, "array lengths must be a number or a `const`", .{}),
        }
    }

    /// The type of a state variable. A type the translation doesn't know is
    /// left to the native engine, which reports it if it can't check it.
    fn stateType(r: *Reader, node: Ast.Node.Index) Error!Type {
        return r.resolveType(node) catch |err| switch (err) {
            error.ModelError => .{ .native_only = r.slice(node) },
            else => err,
        };
    }

    pub fn resolveType(r: *Reader, node: Ast.Node.Index) Error!Type {
        const t = r.tree;
        switch (t.nodeTag(node)) {
            .identifier => {
                const name = t.tokenSlice(t.nodeMainToken(node));
                if (std.mem.eql(u8, name, "bool")) return .bool;
                if (std.mem.eql(u8, name, "void")) return .void;
                if (std.mem.eql(u8, name, "comptime_int")) return .comptime_int;
                if (std.mem.eql(u8, name, "usize")) return .{ .int = .{ .signed = false, .bits = 64 } };
                if (std.mem.eql(u8, name, "isize")) return .{ .int = .{ .signed = true, .bits = 64 } };
                if (name.len >= 2 and (name[0] == 'u' or name[0] == 'i')) {
                    if (std.fmt.parseInt(u16, name[1..], 10)) |bits| {
                        return .{ .int = .{ .signed = name[0] == 'i', .bits = bits } };
                    } else |_| {}
                }
                for (r.enums.items, 0..) |e, i| if (std.mem.eql(u8, e.name, name)) return .{ .enum_type = i };
                return r.fail(node, "tla-zig can't check values of type `{s}`; use bool, an integer type, an enum declared in this file, an optional or an array", .{name});
            },
            .optional_type => {
                const child = try r.a.create(Type);
                child.* = try r.resolveType(t.nodeData(node).node);
                return .{ .optional = child };
            },
            .array_type => {
                const at = t.arrayType(node);
                const child = try r.a.create(Type);
                child.* = try r.resolveType(at.ast.elem_type);
                return .{ .array = .{ .len = try r.constInt(at.ast.elem_count), .child = child } };
            },
            .error_union => {
                const rhs = t.nodeData(node).node_and_node[1];
                if ((try r.resolveType(rhs)) != .void) return r.fail(node, "actions may return `void` or `!void`", .{});
                return .error_void;
            },
            .grouped_expression => return r.resolveType(t.nodeData(node).node_and_token[0]),
            else => return r.fail(node, "tla-zig can't check values of type `{s}`", .{r.slice(node)}),
        }
    }

    fn enumDecl(r: *Reader, name: []const u8, node: Ast.Node.Index) Error!?Enum {
        const t = r.tree;
        var buf: [2]Ast.Node.Index = undefined;
        const cd = t.fullContainerDecl(&buf, node) orelse return null;
        if (t.tokenTag(cd.ast.main_token) != .keyword_enum) return null;
        var fields: std.ArrayList([]const u8) = .empty;
        var values: std.ArrayList(i128) = .empty;
        var next: i128 = 0;
        for (cd.ast.members) |member| {
            const cf = t.fullContainerField(member) orelse continue;
            if (cf.ast.value_expr.unwrap()) |v| next = r.intLiteral(v) orelse
                return r.fail(member, "enum field values must be number literals", .{});
            try fields.append(r.a, t.tokenSlice(cf.ast.main_token));
            try values.append(r.a, next);
            next += 1;
        }
        return .{ .name = name, .fields = fields.items, .values = values.items };
    }

    fn intLiteral(r: *Reader, node: Ast.Node.Index) ?i128 {
        const t = r.tree;
        return switch (t.nodeTag(node)) {
            .number_literal => std.fmt.parseInt(i128, t.tokenSlice(t.nodeMainToken(node)), 0) catch null,
            .negation => if (r.intLiteral(t.nodeData(node).node)) |v| -v else null,
            else => null,
        };
    }

    fn stringList(r: *Reader, node: Ast.Node.Index) Error![]const []const u8 {
        const t = r.tree;
        var buf: [2]Ast.Node.Index = undefined;
        var out: std.ArrayList([]const u8) = .empty;
        if (t.fullArrayInit(&buf, node)) |ai| {
            for (ai.ast.elements) |e| try out.append(r.a, try r.stringLit(e));
            return out.items;
        }
        if (t.fullStructInit(&buf, node)) |si| {
            if (si.ast.fields.len == 0) return out.items;
        }
        return r.fail(node, "expected a list of function names, like .{{ \"a\", \"b\" }}", .{});
    }

    fn stringLit(r: *Reader, node: Ast.Node.Index) Error![]const u8 {
        const t = r.tree;
        if (t.nodeTag(node) != .string_literal) return r.fail(node, "expected a function name in quotes", .{});
        const raw = t.tokenSlice(t.nodeMainToken(node));
        return raw[1 .. raw.len - 1];
    }

    fn readConfig(r: *Reader, node: Ast.Node.Index) Error!Config {
        const t = r.tree;
        var buf: [2]Ast.Node.Index = undefined;
        const si = t.fullStructInit(&buf, node) orelse
            return r.fail(node, "tla_config must be a struct literal: .{{ .fair = .{{\"f\"}} }}", .{});
        var cfg: Config = .{};
        var props: std.ArrayList(Property) = .empty;
        for (si.ast.fields) |field| {
            const name = t.tokenSlice(t.firstToken(field) - 2);
            if (std.mem.eql(u8, name, "constraints")) {
                cfg.constraints = try r.stringList(field);
            } else if (std.mem.eql(u8, name, "fair")) {
                cfg.fair = try r.stringList(field);
            } else if (std.mem.eql(u8, name, "strong_fair")) {
                cfg.strong_fair = try r.stringList(field);
            } else if (std.mem.eql(u8, name, "ignore")) {
                cfg.ignore = try r.stringList(field);
            } else if (std.meta.stringToEnum(PropertyKind, name)) |kind| {
                if (kind == .leads_to) {
                    var b2: [2]Ast.Node.Index = undefined;
                    const list = t.fullArrayInit(&b2, field) orelse
                        return r.fail(field, "leads_to takes pairs: .{{ .{{ \"p\", \"q\" }} }}", .{});
                    for (list.ast.elements) |pair_node| {
                        const pair = try r.stringList(pair_node);
                        if (pair.len != 2) return r.fail(pair_node, "leads_to takes pairs: .{{ \"p\", \"q\" }}", .{});
                        try props.append(r.a, .{ .kind = .leads_to, .p = pair[0], .q = pair[1] });
                    }
                } else {
                    for (try r.stringList(field)) |p| try props.append(r.a, .{ .kind = kind, .p = p });
                }
            } else {
                return r.fail(field, "unknown tla_config field `.{s}`", .{name});
            }
        }
        // Same order as the native engine: eventually, always_eventually,
        // eventually_always, leads_to.
        std.mem.sort(Property, props.items, {}, struct {
            fn lt(_: void, x: Property, y: Property) bool {
                return @backingInt(x.kind) < @backingInt(y.kind);
            }
        }.lt);
        cfg.properties = props.items;
        return cfg;
    }
};

fn contains(list: []const []const u8, name: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, name)) return true;
    return false;
}

pub fn read(a: Allocator, tree: *const Ast, path: []const u8, diag: *Diagnostic) Error!Model {
    var r: Reader = .{ .a = a, .tree = tree, .diag = diag };
    const t = tree;

    // First pass: enums and constants, so types can name them.
    var config_node: ?Ast.Node.Index = null;
    for (t.rootDecls()) |decl| {
        const vd = t.fullVarDecl(decl) orelse continue;
        if (t.tokenTag(vd.ast.mut_token) != .keyword_const) continue;
        const name = t.tokenSlice(vd.ast.mut_token + 1);
        const init_node = vd.ast.init_node.unwrap() orelse continue;
        if (std.mem.eql(u8, name, "tla_config")) {
            config_node = init_node;
            continue;
        }
        if (try r.enumDecl(name, init_node)) |e| {
            try r.enums.append(a, e);
            continue;
        }
        try r.consts.append(a, .{ .name = name, .node = init_node, .ty = vd.ast.type_node.unwrap() });
    }

    const config: Config = if (config_node) |n| try r.readConfig(n) else .{};

    var vars: std.ArrayList(StateVar) = .empty;
    var fns: std.ArrayList(Function) = .empty;
    for (t.rootDecls()) |decl| {
        if (t.fullVarDecl(decl)) |vd| {
            if (t.tokenTag(vd.ast.mut_token) != .keyword_var) continue;
            const name = t.tokenSlice(vd.ast.mut_token + 1);
            if (vd.visib_token == null)
                return r.fail(decl, "state variable `{s}` must be `pub var` so tla-zig can see it", .{name});
            const type_node = vd.ast.type_node.unwrap() orelse
                return r.fail(decl, "state variable `{s}` needs a type, like `pub var {s}: u8 = 0;`", .{ name, name });
            const init_node = vd.ast.init_node.unwrap() orelse
                return r.fail(decl, "state variable `{s}` needs a value (or `= undefined` to try every value)", .{name});
            const is_undefined = t.nodeTag(init_node) == .identifier and
                std.mem.eql(u8, t.tokenSlice(t.nodeMainToken(init_node)), "undefined");
            try vars.append(a, .{
                .name = name,
                .ty = try r.stateType(type_node),
                .init = if (is_undefined) null else init_node,
                .node = decl,
            });
            continue;
        }
        if (t.nodeTag(decl) != .fn_decl) continue;
        var buf: [1]Ast.Node.Index = undefined;
        const proto_node, const body = t.nodeData(decl).node_and_node;
        const proto = t.fullFnProto(&buf, proto_node).?;
        const name_tok = proto.name_token orelse continue;
        const name = t.tokenSlice(name_tok);
        var params: std.ArrayList(Param) = .empty;
        var it = proto.iterate(t);
        var generic = false;
        while (it.next()) |p| {
            const ty_node = p.type_expr orelse {
                generic = true;
                break;
            };
            const pname = if (p.name_token) |tok| t.tokenSlice(tok) else "_";
            const ty = r.resolveType(ty_node) catch |err| switch (err) {
                error.ModelError => if (proto.visib_token != null and !contains(config.ignore, name))
                    Type{ .native_only = r.slice(ty_node) }
                else blk: {
                    generic = true;
                    break :blk Type.unknown;
                },
                else => return err,
            };
            try params.append(a, .{ .name = pname, .ty = ty });
        }
        if (generic) continue;
        const ret_node = proto.ast.return_type.unwrap() orelse continue;
        const ret: Type = r.resolveType(ret_node) catch |err| switch (err) {
            error.ModelError => .unknown,
            else => return err,
        };
        try fns.append(a, .{
            .name = name,
            .is_pub = proto.visib_token != null,
            .params = params.items,
            .ret = ret,
            .body = body,
            .node = decl,
        });
    }

    var m: Model = .{
        .tree = tree,
        .path = path,
        .enums = r.enums.items,
        .consts = r.consts.items,
        .vars = vars.items,
        .fns = fns.items,
        .config = config,
        .actions = &.{},
        .invariants = &.{},
        .init_fn = null,
    };

    // Classify the public functions exactly as the native engine does.
    var actions: std.ArrayList(usize) = .empty;
    var invariants: std.ArrayList(usize) = .empty;
    for (m.fns, 0..) |f, i| {
        if (!f.is_pub) continue;
        if (std.mem.eql(u8, f.name, "init")) {
            m.init_fn = i;
            continue;
        }
        if (std.mem.eql(u8, f.name, "main") or contains(config.ignore, f.name)) continue;
        if (f.ret == .void or f.ret == .error_void) {
            try actions.append(a, i);
            continue;
        }
        if (f.params.len == 0 and f.ret == .bool and !usedByConfig(config, f.name)) try invariants.append(a, i);
    }
    m.actions = actions.items;
    m.invariants = invariants.items;

    // Every name in tla_config must be a rule this file defines.
    for (config.constraints) |n| try checkRuleImpl(&r, &m, n, "constraint");
    for (config.properties) |p| {
        try checkRuleImpl(&r, &m, p.p, "property");
        if (p.kind == .leads_to) try checkRuleImpl(&r, &m, p.q, "property");
    }
    for (config.fair) |n| try checkActionImpl(&r, &m, n);
    for (config.strong_fair) |n| try checkActionImpl(&r, &m, n);
    return m;
}

fn usedByConfig(c: Config, name: []const u8) bool {
    if (contains(c.constraints, name) or contains(c.ignore, name)) return true;
    for (c.properties) |p| if (std.mem.eql(u8, p.p, name) or std.mem.eql(u8, p.q, name)) return true;
    return false;
}

fn checkRuleImpl(r: *Reader, m: *const Model, name: []const u8, what: []const u8) Error!void {
    const i = m.findFn(name) orelse {
        r.diag.message = try std.fmt.allocPrint(r.a, "tla_config names {s} `{s}`, but there is no `pub fn {s}() bool`", .{ what, name, name });
        return error.ModelError;
    };
    const f = m.fns[i];
    if (!f.is_pub or f.params.len != 0 or f.ret != .bool) {
        return r.fail(f.node, "{s} `{s}` must be `pub fn {s}() bool`", .{ what, name, name });
    }
}

fn checkActionImpl(r: *Reader, m: *const Model, name: []const u8) Error!void {
    for (m.actions) |i| if (std.mem.eql(u8, m.fns[i].name, name)) return;
    r.diag.message = try std.fmt.allocPrint(r.a, "tla_config marks `{s}` fair, but it is not an action (a `pub fn` returning `void` or `!void`)", .{name});
    return error.ModelError;
}

/// The values tla-zig tries for an integer type; the same rule as the
/// native engine's `intRange`.
pub fn intRange(i: Type.Int) struct { lo: i128, hi: i128 } {
    if (i.bits <= 3) {
        if (i.signed) {
            const half: i128 = if (i.bits == 0) 0 else @as(i128, 1) << @intCast(i.bits - 1);
            return .{ .lo = -half, .hi = if (i.bits == 0) 0 else half - 1 };
        }
        return .{ .lo = 0, .hi = (@as(i128, 1) << @intCast(i.bits)) - 1 };
    }
    return if (i.signed) .{ .lo = -3, .hi = 3 } else .{ .lo = 0, .hi = 3 };
}

/// The full range of an integer type.
pub fn typeRange(i: Type.Int) struct { lo: i128, hi: i128 } {
    if (i.bits == 0) return .{ .lo = 0, .hi = 0 };
    if (i.signed) {
        const half: i128 = @as(i128, 1) << @intCast(@min(i.bits - 1, 126));
        return .{ .lo = -half, .hi = half - 1 };
    }
    return .{ .lo = 0, .hi = (@as(i128, 1) << @intCast(@min(i.bits, 126))) - 1 };
}
