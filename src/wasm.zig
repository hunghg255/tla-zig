//! The TLA+ translation as a WebAssembly module, for the website's
//! playground. It runs the same code as the CLI: `std.zig.Ast`, then
//! `model.read`, then `translate.translate`.
//!
//! The host writes the Zig source into memory from `alloc`, calls
//! `translate`, and reads a JSON answer at `resultPtr()` / `resultLen()`:
//!
//!     {"ok":true,"module":"tickets","tla":"...","cfg":"..."}
//!     {"ok":false,"stage":"parse"|"model"|"translate","line":12,"message":"..."}
const std = @import("std");
const model = @import("model.zig");
const translate_ = @import("translate.zig");

const gpa = std.heap.wasm_allocator;

var result: []u8 = &.{};

export fn alloc(len: usize) ?[*]u8 {
    const buf = gpa.alloc(u8, len) catch return null;
    return buf.ptr;
}

export fn free(ptr: [*]u8, len: usize) void {
    gpa.free(ptr[0..len]);
}

export fn resultPtr() [*]const u8 {
    return result.ptr;
}

export fn resultLen() usize {
    return result.len;
}

/// Translates the Zig file `name` with contents `src`. Returns false only
/// when out of memory; otherwise the answer is at `resultPtr()`.
export fn translate(name_ptr: [*]const u8, name_len: usize, src_ptr: [*]const u8, src_len: usize) bool {
    if (result.len > 0) gpa.free(result);
    result = &.{};
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const json = run(arena.allocator(), name_ptr[0..name_len], src_ptr[0..src_len]) catch return false;
    result = gpa.dupe(u8, json) catch return false;
    return true;
}

fn run(a: std.mem.Allocator, file: []const u8, src: []const u8) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    const source = try a.dupeSentinel(u8, src, 0);
    var tree = try std.zig.Ast.parse(a, source, .{});
    if (tree.errors.len > 0) {
        const e = tree.errors[0];
        const loc = tree.tokenLocation(0, e.token);
        var msg: std.Io.Writer.Allocating = .init(a);
        try tree.renderError(e, &msg.writer);
        try failure(w, "parse", loc.line + 1, msg.written());
        return out.written();
    }

    var diag: model.Diagnostic = .{};
    const m = model.read(a, &tree, file, &diag) catch |err| switch (err) {
        error.ModelError => {
            try failure(w, "model", diag.line, diag.message);
            return out.written();
        },
        else => return err,
    };

    var tdiag: translate_.Diagnostic = .{};
    const stem = if (std.mem.endsWith(u8, file, ".zig")) file[0 .. file.len - 4] else file;
    var module_name: std.ArrayList(u8) = .empty;
    for (stem) |c| try module_name.append(a, if (std.ascii.isAlphanumeric(c)) c else '_');
    if (module_name.items.len == 0 or std.ascii.isDigit(module_name.items[0])) try module_name.insert(a, 0, 'M');
    const o = translate_.translate(a, &m, file, module_name.items, &tdiag) catch |err| switch (err) {
        error.Unsupported => {
            try failure(w, "translate", tdiag.line, tdiag.message);
            return out.written();
        },
        else => return err,
    };
    try w.writeAll("{\"ok\":true,\"module\":");
    try std.json.Stringify.encodeJsonString(o.module_name, .{}, w);
    try w.writeAll(",\"tla\":");
    try std.json.Stringify.encodeJsonString(o.tla, .{}, w);
    try w.writeAll(",\"cfg\":");
    try std.json.Stringify.encodeJsonString(o.cfg, .{}, w);
    try w.writeAll(",\"skipped\":[");
    for (m.skipped, 0..) |s, i| {
        if (i > 0) try w.writeAll(",");
        try w.print("{{\"line\":{d},\"why\":\"{t}\",\"name\":", .{ s.line, s.why });
        try std.json.Stringify.encodeJsonString(s.name, .{}, w);
        try w.writeAll("}");
    }
    try w.writeAll("],\"maybeRules\":[");
    for (o.maybe_rules, 0..) |fi, i| {
        if (i > 0) try w.writeAll(",");
        try w.print("{{\"line\":{d},\"name\":", .{m.line(m.fns[fi].node)});
        try std.json.Stringify.encodeJsonString(m.fns[fi].name, .{}, w);
        try w.writeAll("}");
    }
    try w.writeAll("]}");
    return out.written();
}

fn failure(w: *std.Io.Writer, stage: []const u8, line: usize, message: []const u8) !void {
    try w.print("{{\"ok\":false,\"stage\":\"{s}\",\"line\":{d},\"message\":", .{ stage, line });
    try std.json.Stringify.encodeJsonString(message, .{}, w);
    try w.writeAll("}");
}
