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
    /// `error.Full`, or the `err` of `catch |err|`.
    error_value,
    /// A type the translation can't name; only fine where its value is unused.
    unknown,
    /// A struct or tagged union in the model file: an index into
    /// `Model.structs`.
    struct_type: usize,
    /// A type only the native engine checks, such as a struct or a type
    /// from another file; holds the type's source text.
    native_only: []const u8,

    pub const Int = struct { signed: bool, bits: u16 };
    pub const Array = struct { len: usize, child: *const Type };

    pub fn eql(a: Type, b: Type) bool {
        return switch (a) {
            .bool, .comptime_int, .void, .error_void, .error_value, .unknown => std.meta.activeTag(a) == std.meta.activeTag(b),
            .native_only => |n| b == .native_only and std.mem.eql(u8, n, b.native_only),
            .int => |i| b == .int and b.int.signed == i.signed and b.int.bits == i.bits,
            .enum_type => |e| b == .enum_type and b.enum_type == e,
            .struct_type => |x| b == .struct_type and b.struct_type == x,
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
    /// Where it is declared; null for the tag of a `union(enum)`.
    node: ?Ast.Node.Index = null,
};

/// A struct, or a tagged union when `tag` is set.
pub const Struct = struct {
    name: []const u8,
    node: Ast.Node.Index,
    /// For a union: its tag, an index into `Model.enums`. A field without a
    /// payload has the type `void`.
    tag: ?usize = null,
    fields: []const Field,
    /// False when a field has a type tla-zig can't translate: the struct is
    /// then left to the native engine.
    ok: bool,
    /// Names declared `const Self = @This();` inside the struct.
    self_names: []const []const u8 = &.{},
    /// When not `ok`: why, for the error message.
    why: []const u8 = "",

    pub const Field = struct {
        name: []const u8,
        ty: Type,
        /// The default value, as in `count: u8 = 0`.
        default: ?Ast.Node.Index,
    };

    pub fn field(s: Struct, n: []const u8) ?Field {
        for (s.fields) |f| if (std.mem.eql(u8, f.name, n)) return f;
        return null;
    }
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
    /// For a pointer or slice: the type it points to, or of its elements.
    ty: Type,
    ptr: Ptr = .none,

    pub const Ptr = enum {
        none,
        /// `*const T`, `*T`
        one_const,
        one,
        /// `[]const T`, `[]T`
        slice_const,
        slice,

        pub fn text(p: Ptr) []const u8 {
            return switch (p) {
                .none => "",
                .one_const => "*const ",
                .one => "*",
                .slice_const => "[]const ",
                .slice => "[]",
            };
        }
    };
};

pub const Function = struct {
    name: []const u8,
    is_pub: bool,
    params: []const Param,
    /// For a function that can return an error, what it returns otherwise.
    ret: Type,
    ret_error: bool = false,
    body: Ast.Node.Index,
    node: Ast.Node.Index,
    /// For a method: the struct it is declared in.
    owner: ?usize = null,
    /// For a function declared inside an enum: that enum.
    enum_owner: ?usize = null,

    /// Whether a call may change what its arguments point to.
    pub fn writesArgs(f: Function) bool {
        for (f.params) |p| if (p.ptr == .one or p.ptr == .slice) return true;
        return false;
    }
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

/// A `pub fn` that nothing calls, because its arguments can't be listed.
/// Left unsaid, a model passes without that function ever running.
pub const Skipped = struct {
    name: []const u8,
    line: usize,
    why: Why,

    pub const Why = enum { generic, no_values, too_many };

    pub fn reason(s: Skipped) []const u8 {
        return switch (s.why) {
            .generic => "it is generic, so its parameters have no list of values",
            .no_values => "a parameter has no finite list of values",
            .too_many => std.fmt.comptimePrint("it has more than {d} lists of arguments", .{max_value_combos}),
        };
    }
};

pub const Model = struct {
    tree: *const Ast,
    path: []const u8,
    enums: []const Enum,
    structs: []const Struct,
    consts: []const Const,
    vars: []const StateVar,
    fns: []const Function,
    config: Config,
    /// Indices into `fns`.
    actions: []const usize,
    invariants: []const usize,
    init_fn: ?usize,
    skipped: []const Skipped = &.{},

    pub fn findFn(m: *const Model, name: []const u8) ?usize {
        for (m.fns, 0..) |f, i| if (f.owner == null and f.enum_owner == null and std.mem.eql(u8, f.name, name)) return i;
        return null;
    }

    pub fn findEnumMethod(m: *const Model, owner: usize, name: []const u8) ?usize {
        for (m.fns, 0..) |f, i| if (f.enum_owner == owner and std.mem.eql(u8, f.name, name)) return i;
        return null;
    }

    pub fn findMethod(m: *const Model, owner: usize, name: []const u8) ?usize {
        for (m.fns, 0..) |f, i| if (f.owner == owner and std.mem.eql(u8, f.name, name)) return i;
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

    pub fn findStruct(m: *const Model, name: []const u8) ?usize {
        for (m.structs, 0..) |x, i| if (std.mem.eql(u8, x.name, name)) return i;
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

fn isStructDecl(t: *const Ast, node: Ast.Node.Index) bool {
    var buf: [2]Ast.Node.Index = undefined;
    const cd = t.fullContainerDecl(&buf, node) orelse return false;
    return switch (t.tokenTag(cd.ast.main_token)) {
        .keyword_struct, .keyword_union => true,
        else => false,
    };
}

/// `U` in `std.meta.Tag(U)`.
pub fn tagOfArg(t: *const Ast, node: Ast.Node.Index) ?Ast.Node.Index {
    var buf: [1]Ast.Node.Index = undefined;
    const call = t.fullCall(&buf, node) orelse return null;
    if (call.ast.params.len != 1 or !std.mem.eql(u8, t.getNodeSource(call.ast.fn_expr), "std.meta.Tag")) return null;
    return call.ast.params[0];
}

const Reader = struct {
    a: Allocator,
    tree: *const Ast,
    diag: *Diagnostic,
    enums: std.ArrayList(Enum) = .empty,
    structs: std.ArrayList(Struct) = .empty,
    consts: std.ArrayList(Const) = .empty,
    /// Inside a struct's methods: that struct, so `Self` and `@This()` name it.
    this: ?usize = null,
    alias_depth: u8 = 0,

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

    /// Why a function that returns a value can't be called, if it can't. A
    /// type this file doesn't show may be fine for the native engine, so
    /// only slices, pointers and floats are ruled out here.
    fn unlistable(r: *Reader, m: *const Model, f: Function, proto: Ast.full.FnProto) Error!?Skipped.Why {
        var n: usize = 1;
        for (f.params) |p| {
            if (p.ty == .native_only or p.ptr != .none) continue;
            n = @min(max_value_combos + 1, n * domainSize(m, p.ty));
        }
        var it = proto.iterate(r.tree);
        while (it.next()) |p| if (r.noValues(p.type_expr.?, 0)) return .no_values;
        return if (n > max_value_combos) .too_many else null;
    }

    fn noValues(r: *Reader, node: Ast.Node.Index, depth: u32) bool {
        const t = r.tree;
        if (depth > 8) return false;
        if (t.fullPtrType(node) != null) return true;
        switch (t.nodeTag(node)) {
            .optional_type => return r.noValues(t.nodeData(node).node, depth + 1),
            .array_type, .array_type_sentinel => return r.noValues(t.arrayType(node).ast.elem_type, depth + 1),
            .identifier => {
                const name = t.tokenSlice(t.nodeMainToken(node));
                if (name[0] == 'f') if (std.fmt.parseInt(u16, name[1..], 10)) |_| return true else |_| {};
                for (r.consts.items) |c| if (std.mem.eql(u8, c.name, name)) return r.noValues(c.node, depth + 1);
                return false;
            },
            else => return false,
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

    /// The type of an enum, struct or union written in place, as in
    /// `active: struct { owner: u2 }`.
    fn inPlace(r: *Reader, node: Ast.Node.Index) Error!Type {
        for (r.enums.items, 0..) |e, i| if (e.node == node) return .{ .enum_type = i };
        if (!isStructDecl(r.tree, node)) {
            const e = try r.enumDecl("enum", node) orelse
                return r.fail(node, "tla-zig can't check values of this type", .{});
            try r.enums.append(r.a, e);
            return .{ .enum_type = r.enums.items.len - 1 };
        }
        const i = for (r.structs.items, 0..) |x, i| {
            if (x.node == node) break i;
        } else blk: {
            var buf: [2]Ast.Node.Index = undefined;
            const kind = r.tree.tokenSlice(r.tree.fullContainerDecl(&buf, node).?.ast.main_token);
            try r.structs.append(r.a, .{ .name = kind, .node = node, .fields = &.{}, .ok = false });
            break :blk r.structs.items.len - 1;
        };
        try r.readStruct(i);
        const x = r.structs.items[i];
        if (!x.ok) return r.fail(node, "{s}", .{x.why});
        return .{ .struct_type = i };
    }

    fn readStruct(r: *Reader, i: usize) Error!void {
        const x = r.structs.items[i];
        if (x.ok) return;
        // Reading it can add in-place types, which moves the list.
        const read_now = try r.structDecl(x.name, x.node);
        r.structs.items[i] = read_now;
    }

    pub fn resolveType(r: *Reader, node: Ast.Node.Index) Error!Type {
        const t = r.tree;
        var cbuf: [2]Ast.Node.Index = undefined;
        if (t.fullContainerDecl(&cbuf, node) != null) return r.inPlace(node);
        if (tagOfArg(t, node)) |arg| {
            const ty = try r.resolveType(arg);
            if (ty == .struct_type) if (r.structs.items[ty.struct_type].tag) |e| return .{ .enum_type = e };
            return r.fail(node, "std.meta.Tag needs a tagged union", .{});
        }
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
                if (r.this) |x| for (r.structs.items[x].self_names) |sn| if (std.mem.eql(u8, sn, name)) return .{ .struct_type = x };
                // `const Id = u32;`: a name for a type.
                for (r.consts.items) |c| if (std.mem.eql(u8, c.name, name)) {
                    if (r.alias_depth < 8) {
                        r.alias_depth += 1;
                        defer r.alias_depth -= 1;
                        return r.resolveType(c.node);
                    }
                };
                for (r.structs.items, 0..) |x, i| if (std.mem.eql(u8, x.name, name)) {
                    if (!x.ok) return r.fail(node, "tla-zig can't translate `{s}`: {s}", .{ name, x.why });
                    return .{ .struct_type = i };
                };
                return r.fail(node, "tla-zig can't check values of type `{s}`; use bool, an integer type, an enum, a struct or a tagged union declared in this file, an optional or an array", .{name});
            },
            .optional_type => {
                const child = try r.a.create(Type);
                child.* = try r.resolveType(t.nodeData(node).node);
                // Both nulls would be the same value.
                if (child.* == .optional) return r.fail(node, "tla-zig can't translate an optional of an optional", .{});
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
            .builtin_call_two => {
                if (r.this) |x| if (std.mem.eql(u8, t.tokenSlice(t.nodeMainToken(node)), "@This")) return .{ .struct_type = x };
                return r.fail(node, "tla-zig can't check values of type `{s}`", .{r.slice(node)});
            },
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
        return .{ .name = name, .fields = fields.items, .values = values.items, .node = node };
    }

    /// A function declared at the top of the file. `null` for one tla-zig
    /// skips: generic, or a helper with a type it doesn't know.
    fn returnType(r: *Reader, node: Ast.Node.Index) Error!struct { Type, bool } {
        const t = r.tree;
        // `!T` is T after a `!`; `E!T` is one node.
        const inferred = t.tokenTag(t.firstToken(node) - 1) == .bang;
        const full = t.nodeTag(node) == .error_union;
        const payload = if (full) t.nodeData(node).node_and_node[1] else node;
        const ty = r.resolveType(payload) catch |err| switch (err) {
            error.ModelError => Type.unknown,
            else => return err,
        };
        return .{ ty, inferred or full };
    }

    /// The type of a parameter, also `*T`, `*const T`, `[]T` and `[]const T`.
    fn paramType(r: *Reader, node: Ast.Node.Index) Error!struct { Type, Param.Ptr } {
        const pt = r.tree.fullPtrType(node) orelse return .{ try r.resolveType(node), .none };
        if (pt.ast.sentinel != .none) return r.fail(node, "sentinel-terminated pointers are not translated", .{});
        const is_const = pt.const_token != null;
        const ptr: Param.Ptr = switch (pt.size) {
            .one => if (is_const) .one_const else .one,
            .slice => if (is_const) .slice_const else .slice,
            else => return r.fail(node, "this kind of pointer is not translated", .{}),
        };
        return .{ try r.resolveType(pt.ast.child_type), ptr };
    }

    fn readFn(r: *Reader, decl: Ast.Node.Index, config: Config) Error!?Function {
        const t = r.tree;
        var buf: [1]Ast.Node.Index = undefined;
        const proto_node, const body = t.nodeData(decl).node_and_node;
        const proto = t.fullFnProto(&buf, proto_node).?;
        const name_tok = proto.name_token orelse return null;
        const name = t.tokenSlice(name_tok);
        var params: std.ArrayList(Param) = .empty;
        var it = proto.iterate(t);
        while (it.next()) |p| {
            const ty_node = p.type_expr orelse return null;
            const pname = if (p.name_token) |tok| t.tokenSlice(tok) else "_";
            const ty, const ptr = r.paramType(ty_node) catch |err| switch (err) {
                error.ModelError => if (proto.visib_token != null and !contains(config.ignore, name))
                    .{ Type{ .native_only = r.slice(ty_node) }, .none }
                else
                    return null,
                else => return err,
            };
            try params.append(r.a, .{ .name = pname, .ty = ty, .ptr = ptr });
        }
        const ret_node = proto.ast.return_type.unwrap() orelse return null;
        const ret, const ret_error = try r.returnType(ret_node);
        return .{
            .name = name,
            .is_pub = proto.visib_token != null,
            .params = params.items,
            .ret = ret,
            .ret_error = ret_error,
            .body = body,
            .node = decl,
        };
    }

    /// A function declared inside struct `owner`. `null` when a type is unknown:
    /// calls to it then don't translate.
    fn readMethod(r: *Reader, decl: Ast.Node.Index, owner_ty: Type) Error!?Function {
        const t = r.tree;
        var buf: [1]Ast.Node.Index = undefined;
        const proto_node, const body = t.nodeData(decl).node_and_node;
        const proto = t.fullFnProto(&buf, proto_node).?;
        const name_tok = proto.name_token orelse return null;
        var params: std.ArrayList(Param) = .empty;
        var it = proto.iterate(t);
        while (it.next()) |p| {
            const ty_node = p.type_expr orelse return null;
            const pname = if (p.name_token) |tok| t.tokenSlice(tok) else "_";
            const ty, const ptr = r.paramType(ty_node) catch |err| switch (err) {
                error.ModelError => return null,
                else => return err,
            };
            try params.append(r.a, .{ .name = pname, .ty = ty, .ptr = ptr });
        }
        const ret_node = proto.ast.return_type.unwrap() orelse return null;
        const ret, const ret_error = try r.returnType(ret_node);
        return .{
            .name = t.tokenSlice(name_tok),
            .is_pub = proto.visib_token != null,
            .params = params.items,
            .ret = ret,
            .ret_error = ret_error,
            .body = body,
            .node = decl,
            .owner = if (owner_ty == .struct_type) owner_ty.struct_type else null,
            .enum_owner = if (owner_ty == .enum_type) owner_ty.enum_type else null,
        };
    }

    fn structDecl(r: *Reader, name: []const u8, node: Ast.Node.Index) Error!Struct {
        const t = r.tree;
        var buf: [2]Ast.Node.Index = undefined;
        const cd = t.fullContainerDecl(&buf, node).?;
        var fields: std.ArrayList(Struct.Field) = .empty;
        var ok = true;
        var why: []const u8 = "";
        const is_union = t.tokenTag(cd.ast.main_token) == .keyword_union;
        var tag_names: std.ArrayList([]const u8) = .empty;
        var tag_values: std.ArrayList(i128) = .empty;
        var self_names: std.ArrayList([]const u8) = .empty;
        for (cd.ast.members) |member| {
            if (t.fullVarDecl(member)) |vd| {
                const init_node = vd.ast.init_node.unwrap() orelse continue;
                if (t.nodeTag(init_node) == .builtin_call_two and std.mem.eql(u8, t.tokenSlice(t.nodeMainToken(init_node)), "@This"))
                    try self_names.append(r.a, t.tokenSlice(vd.ast.mut_token + 1));
                continue;
            }
            var cf = t.fullContainerField(member) orelse continue;
            if (cf.comptime_token != null) continue;
            if (is_union) {
                cf.convertToNonTupleLike(t);
                const last: i128 = if (tag_values.items.len > 0) tag_values.items[tag_values.items.len - 1] else -1;
                const value = if (cf.ast.value_expr.unwrap()) |v| r.intLiteral(v) orelse {
                    ok = false;
                    why = "its tag values must be number literals";
                    continue;
                } else last + 1;
                try tag_names.append(r.a, t.tokenSlice(cf.ast.main_token));
                try tag_values.append(r.a, value);
                if (cf.ast.type_expr.unwrap() == null) {
                    try fields.append(r.a, .{ .name = t.tokenSlice(cf.ast.main_token), .ty = .void, .default = null });
                    continue;
                }
            }
            const type_node = cf.ast.type_expr.unwrap() orelse {
                ok = false;
                why = "a field has no type";
                continue;
            };
            var d: Diagnostic = .{};
            const outer = r.diag;
            r.diag = &d;
            defer r.diag = outer;
            const ty = r.resolveType(type_node) catch |err| switch (err) {
                error.ModelError => {
                    if (ok) why = try std.fmt.allocPrint(r.a, "field `{s}`: {s}", .{ t.tokenSlice(cf.ast.main_token), d.message });
                    ok = false;
                    continue;
                },
                else => return err,
            };
            try fields.append(r.a, .{ .name = t.tokenSlice(cf.ast.main_token), .ty = ty, .default = if (is_union) null else cf.ast.value_expr.unwrap() });
        }
        var tag: ?usize = null;
        if (is_union and ok) {
            if (cd.ast.enum_token != null) {
                // `union(enum)`: the tag is an enum of its own.
                try r.enums.append(r.a, .{ .name = "enum", .fields = tag_names.items, .values = tag_values.items });
                tag = r.enums.items.len - 1;
            } else if (cd.ast.arg.unwrap()) |arg| {
                const ty = r.resolveType(arg) catch |err| switch (err) {
                    error.ModelError => Type.unknown,
                    else => return err,
                };
                if (ty == .enum_type) tag = ty.enum_type else {
                    ok = false;
                    why = "its tag must be an enum declared in this file";
                }
            } else {
                ok = false;
                why = "it has no tag, so its active field is unknown; write `union(enum)`";
            }
        }
        return .{ .name = name, .node = node, .tag = tag, .fields = fields.items, .ok = ok, .self_names = self_names.items, .why = why };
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

    // First pass: enums, structs and constants, so types can name them.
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
        if (isStructDecl(t, init_node)) {
            try r.structs.append(a, .{ .name = name, .node = init_node, .fields = &.{}, .ok = false });
            continue;
        }
        try r.consts.append(a, .{ .name = name, .node = init_node, .ty = vd.ast.type_node.unwrap() });
    }

    // Struct fields, once every struct's name is known. A struct whose
    // field names a struct declared below it is read on a later round.
    const named = r.structs.items.len;
    for (0..named + 1) |_| {
        for (0..named) |i| try r.readStruct(i);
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
        if (try r.readFn(decl, config)) |f| try fns.append(a, f);
    }

    // Methods of the structs the translation can handle.
    var si: usize = 0;
    while (si < r.structs.items.len) : (si += 1) {
        if (!r.structs.items[si].ok) continue;
        var buf: [2]Ast.Node.Index = undefined;
        const cd = t.fullContainerDecl(&buf, r.structs.items[si].node).?;
        r.this = si;
        defer r.this = null;
        for (cd.ast.members) |member| {
            if (t.nodeTag(member) != .fn_decl) continue;
            if (try r.readMethod(member, .{ .struct_type = si })) |f| try fns.append(a, f);
        }
    }
    // Functions declared inside enums.
    var ei: usize = 0;
    while (ei < r.enums.items.len) : (ei += 1) {
        var buf: [2]Ast.Node.Index = undefined;
        const cd = t.fullContainerDecl(&buf, r.enums.items[ei].node orelse continue).?;
        for (cd.ast.members) |member| {
            if (t.nodeTag(member) != .fn_decl) continue;
            if (try r.readMethod(member, .{ .enum_type = ei })) |f| try fns.append(a, f);
        }
    }

    var m: Model = .{
        .tree = tree,
        .path = path,
        .enums = r.enums.items,
        .structs = r.structs.items,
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
    var skipped: std.ArrayList(Skipped) = .empty;
    for (t.rootDecls()) |decl| {
        if (t.nodeTag(decl) != .fn_decl) continue;
        var buf: [1]Ast.Node.Index = undefined;
        const proto = t.fullFnProto(&buf, t.nodeData(decl).node_and_node[0]).?;
        if (proto.visib_token == null) continue;
        const name = t.tokenSlice(proto.name_token orelse continue);
        const at: ?usize = for (m.fns, 0..) |f, i| {
            if (f.node == decl) break i;
        } else null;
        if (std.mem.eql(u8, name, "init")) {
            m.init_fn = at;
            continue;
        }
        if (std.mem.eql(u8, name, "main") or contains(config.ignore, name)) continue;
        const ret = t.getNodeSource(proto.ast.return_type.unwrap() orelse continue);
        // A type constructor, or a helper that always panics.
        if (std.mem.eql(u8, ret, "type") or std.mem.eql(u8, ret, "noreturn") or std.mem.startsWith(u8, ret, "comptime_")) continue;

        var why: ?Skipped.Why = null;
        var it = proto.iterate(t);
        while (it.next()) |p| {
            if (p.type_expr == null) why = .generic;
            if (p.comptime_noalias) |tok| {
                if (t.tokenTag(tok) == .keyword_comptime) why = .generic;
            }
        }
        if (why == null) {
            const i = at orelse continue;
            const f = m.fns[i];
            if (isRule(f)) {
                if (!usedByConfig(config, name)) try invariants.append(a, i);
                continue;
            }
            if (f.ret != .void) why = try r.unlistable(&m, f, proto);
            if (why == null) {
                try actions.append(a, i);
                continue;
            }
        }
        try skipped.append(a, .{ .name = name, .line = m.line(decl), .why = why.? });
    }
    m.skipped = skipped.items;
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

pub fn isRule(f: Function) bool {
    return f.params.len == 0 and f.ret == .bool and !f.ret_error;
}

/// A function that returns a value is called only if it has at most this
/// many lists of arguments; the same number as in the native engine.
pub const max_value_combos = 1_000_000;

/// How many values tla-zig tries for `t`, up to just past
/// `max_value_combos`. 0 for a type only the native engine knows.
pub fn domainSize(m: *const Model, t: Type) usize {
    const cap = max_value_combos + 1;
    return @min(cap, switch (t) {
        .bool => 2,
        .int => |i| @as(usize, @intCast(intRange(i).hi - intRange(i).lo + 1)),
        .enum_type => |e| m.enums[e].fields.len,
        .optional => |o| if (domainSize(m, o.*) == 0) 0 else domainSize(m, o.*) + 1,
        .array => |arr| blk: {
            const child = domainSize(m, arr.child.*);
            if (child < 2) break :blk if (arr.len == 0) 1 else child;
            var n: usize = 1;
            for (0..arr.len) |_| {
                n *= child;
                if (n >= cap) break;
            }
            break :blk n;
        },
        .struct_type => |x| blk: {
            if (m.structs[x].tag != null) {
                var n: usize = 0;
                for (m.structs[x].fields) |f| {
                    const k = if (f.ty == .void) 1 else domainSize(m, f.ty);
                    if (k == 0) break :blk 0;
                    n = @min(cap, n + k);
                }
                break :blk n;
            }
            var n: usize = 1;
            for (m.structs[x].fields) |f| n = @min(cap, n * domainSize(m, f.ty));
            break :blk n;
        },
        else => 0,
    });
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
    if (!f.is_pub or !isRule(f)) {
        return r.fail(f.node, "{s} `{s}` must be `pub fn {s}() bool`", .{ what, name, name });
    }
}

fn checkActionImpl(r: *Reader, m: *const Model, name: []const u8) Error!void {
    for (m.actions) |i| if (std.mem.eql(u8, m.fns[i].name, name)) return;
    r.diag.message = try std.fmt.allocPrint(r.a, "tla_config marks `{s}` fair, but it is not an action (a `pub fn` that tla-zig calls)", .{name});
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
