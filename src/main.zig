//! tla-zig: formal verification for Zig.
//!
//!     tla-zig model.zig
//!
//! reads the model, then checks every order of every call:
//!
//!   * the native engine builds your real Zig code into a checker (comptime
//!     reflection, see `runtime/tla.zig`) and runs it;
//!   * the TLA+ translation (`translate.zig`) is checked by TLC, the
//!     official TLA+ model checker.
//!
//! `--engine both` runs the two and reports a tla-zig bug if they disagree.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const model = @import("model.zig");
const translate = @import("translate.zig");

const runtime_source = @embedFile("runtime/tla.zig");
const version = "0.1.0";

const usage =
    \\tla-zig - find the bugs your Zig tests miss
    \\
    \\Usage: tla-zig [options] <model.zig>...
    \\
    \\tla-zig checks every order of calls to your `pub fn`s, with every value
    \\their parameters can take, and reports the shortest list of calls that
    \\breaks a rule (a `pub fn ...() bool`) or makes your code panic.
    \\
    \\Options:
    \\  --engine <e>       native (default): run your real Zig code
    \\                     tlc:    translate to TLA+ and run TLC (needs Java)
    \\                     both:   run both and compare the answers
    \\  --max-states <n>   stop after n distinct states (default 1000000)
    \\  --deadlock         also report a state from which no call changes anything
    \\  --call-timeout <s> report a call that runs longer than s seconds as an
    \\                     endless loop, native engine (default 10, 0: never)
    \\  --release          build the native checker with -OReleaseSafe (faster,
    \\                     shorter stack traces)
    \\  --emit-tla <dir>   write the TLA+ module and TLC config to <dir>
    \\  --explain          show what tla-zig found in the file and stop
    \\  --zig <path>       the zig compiler to use (default: zig, or $ZIG)
    \\  --tlc-jar <path>   tla2tools.jar (default: $TLA2TOOLS_JAR)
    \\  --java <path>      the java executable (default: java)
    \\  -h, --help         show this help
    \\  --version          print the version
    \\
    \\Exit status: 0 no error found, 1 a rule broke or the code panicked,
    \\2 the search did not finish, 3 the model could not be checked.
    \\
;

const Engine = enum { native, tlc, both };

const Options = struct {
    paths: []const []const u8 = &.{},
    engine: Engine = .native,
    max_states: usize = 1_000_000,
    deadlock: bool = false,
    call_timeout: u32 = 10,
    release: bool = false,
    emit_tla: ?[]const u8 = null,
    explain: bool = false,
    zig: []const u8 = "zig",
    tlc_jar: ?[]const u8 = null,
    java: []const u8 = "java",
};

/// What one engine found, for the comparison.
const Summary = struct {
    verdict: []const u8 = "",
    name: []const u8 = "",
    distinct: ?usize = null,
    trace: ?usize = null,
    /// The code runs deeper than its TLA+ translation: no answer.
    limited: bool = false,
};

const Ctx = struct {
    a: Allocator,
    io: Io,
    out: *Io.Writer,
    env: *std.process.Environ.Map,
};

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    var buf: [16 * 1024]u8 = undefined;
    var fw = Io.File.stdout().writer(init.io, &buf);
    const out = &fw.interface;
    defer out.flush() catch {};
    const ctx: Ctx = .{ .a = a, .io = init.io, .out = out, .env = init.environ_map };

    const args = try init.minimal.args.toSlice(a);
    var opts: Options = .{};
    if (init.environ_map.get("ZIG")) |z| opts.zig = z;
    if (init.environ_map.get("TLA2TOOLS_JAR")) |j| opts.tlc_jar = j;

    var paths: std.ArrayList([]const u8) = .empty;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg: []const u8 = args[i];
        const needs_value = std.mem.eql(u8, arg, "--engine") or std.mem.eql(u8, arg, "--max-states") or std.mem.eql(u8, arg, "--call-timeout") or
            std.mem.eql(u8, arg, "--emit-tla") or std.mem.eql(u8, arg, "--zig") or
            std.mem.eql(u8, arg, "--tlc-jar") or std.mem.eql(u8, arg, "--java");
        if (needs_value and i + 1 >= args.len) {
            try out.print("tla-zig: {s} needs a value\n", .{arg});
            return 2;
        }
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            try out.writeAll(usage);
            return 0;
        } else if (std.mem.eql(u8, arg, "--version")) {
            try out.print("tla-zig {s}\n", .{version});
            return 0;
        } else if (std.mem.eql(u8, arg, "--engine")) {
            i += 1;
            opts.engine = std.meta.stringToEnum(Engine, args[i]) orelse {
                try out.print("tla-zig: unknown engine `{s}` (native, tlc or both)\n", .{args[i]});
                return 2;
            };
        } else if (std.mem.eql(u8, arg, "--max-states")) {
            i += 1;
            opts.max_states = std.fmt.parseInt(usize, args[i], 10) catch {
                try out.print("tla-zig: --max-states needs a number\n", .{});
                return 2;
            };
        } else if (std.mem.eql(u8, arg, "--call-timeout")) {
            i += 1;
            opts.call_timeout = std.fmt.parseInt(u32, args[i], 10) catch {
                try out.print("tla-zig: --call-timeout needs a number of seconds\n", .{});
                return 2;
            };
        } else if (std.mem.eql(u8, arg, "--deadlock")) {
            opts.deadlock = true;
        } else if (std.mem.eql(u8, arg, "--release")) {
            opts.release = true;
        } else if (std.mem.eql(u8, arg, "--emit-tla")) {
            i += 1;
            opts.emit_tla = args[i];
        } else if (std.mem.eql(u8, arg, "--explain")) {
            opts.explain = true;
        } else if (std.mem.eql(u8, arg, "--zig")) {
            i += 1;
            opts.zig = args[i];
        } else if (std.mem.eql(u8, arg, "--tlc-jar")) {
            i += 1;
            opts.tlc_jar = args[i];
        } else if (std.mem.eql(u8, arg, "--java")) {
            i += 1;
            opts.java = args[i];
        } else if (arg.len > 0 and arg[0] == '-') {
            try out.print("tla-zig: unknown option `{s}`\n\n{s}", .{ arg, usage });
            return 2;
        } else {
            try paths.append(a, arg);
        }
    }
    opts.paths = paths.items;
    if (opts.paths.len == 0) {
        try out.writeAll(usage);
        return 2;
    }
    if (opts.paths.len == 1) return run(ctx, opts, opts.paths[0]);

    // Several models: check them all, and exit with the first failure.
    var code: u8 = 0;
    var failed: std.ArrayList([]const u8) = .empty;
    for (opts.paths, 0..) |path, n| {
        try out.print("{s}== {s}\n", .{ if (n > 0) "\n" else "", path });
        try out.flush();
        const c = try run(ctx, opts, path);
        if (c != 0) try failed.append(a, path);
        if (code == 0) code = c;
    }
    if (opts.explain or opts.emit_tla != null) return code;
    try out.print("\n{d} of {d} models passed.\n", .{ opts.paths.len - failed.items.len, opts.paths.len });
    for (failed.items) |f| try out.print("  failed: {s}\n", .{f});
    return code;
}

fn run(ctx: Ctx, opts: Options, path: []const u8) !u8 {
    const a = ctx.a;
    const out = ctx.out;
    const abs_path = Io.Dir.cwd().realPathFileAlloc(ctx.io, path, a) catch |err| {
        try out.print("tla-zig: can't open {s}: {t}\n", .{ path, err });
        return 3;
    };
    const source = try Io.Dir.cwd().readFileAlloc(ctx.io, path, a, .limited(16 * 1024 * 1024));
    const source_z = try a.dupeSentinel(u8, source, 0);
    var tree = try std.zig.Ast.parse(a, source_z, .{});
    if (tree.errors.len > 0) {
        for (tree.errors) |e| {
            const loc = tree.tokenLocation(0, e.token);
            try out.print("{s}:{d}:{d}: error: ", .{ path, loc.line + 1, loc.column + 1 });
            try tree.renderError(e, out);
            try out.writeAll("\n");
        }
        return 3;
    }
    const file = std.fs.path.basename(path);

    var diag: model.Diagnostic = .{};
    const m = model.read(a, &tree, abs_path, &diag) catch |err| switch (err) {
        error.ModelError => {
            if (diag.line > 0) {
                try out.print("{s}:{d}: error: {s}\n", .{ path, diag.line, diag.message });
            } else {
                try out.print("{s}: error: {s}\n", .{ path, diag.message });
            }
            return 3;
        },
        else => return err,
    };

    // The TLA+ translation. The native engine doesn't need it, so a file
    // the translation can't handle is still checked natively.
    var tdiag: translate.Diagnostic = .{};
    const module_name = try moduleName(a, file);
    var tla: ?translate.Output = translate.translate(a, &m, file, module_name, &tdiag) catch |err| switch (err) {
        error.Unsupported => null,
        else => return err,
    };
    const tla_error = if (tla == null) try std.fmt.allocPrint(a, "{s}:{d}: {s}", .{ path, tdiag.line, tdiag.message }) else "";

    if (opts.deadlock) if (tla) |*o| {
        o.cfg = try std.mem.replaceOwned(u8, a, o.cfg, "CHECK_DEADLOCK FALSE", "CHECK_DEADLOCK TRUE");
    };

    if (opts.explain) {
        try explain(ctx, &m, file, tla_error);
        return 0;
    }

    if (opts.emit_tla) |dir| {
        const o = tla orelse {
            try out.print("tla-zig: the TLA+ translation failed: {s}\n", .{tla_error});
            return 3;
        };
        try writeTla(ctx, dir, o);
        try out.print("Wrote {s}/{s}.tla and {s}/{s}.cfg\n", .{ dir, o.module_name, dir, o.module_name });
        return 0;
    }

    // The native engine reports the other reasons itself: it knows every type.
    for (m.skipped) |s| {
        if (s.why != .generic and opts.engine != .tlc) continue;
        try out.print("Note: tla-zig never calls {s}: {s}.\n", .{ s.name, s.reason() });
    }
    if (opts.engine == .tlc) if (tla) |o| for (o.maybe_rules) |fi| {
        try out.print("Note: {s} only reads, and a `false` from it is not reported. If it is a rule, write it without parameters, returning `bool`.\n", .{m.fns[fi].name});
    };
    if (m.actions.len == 0) {
        try out.print("Note: {s} has no actions, so only the initial states are checked.\n", .{file});
    } else if (m.invariants.len == 0 and m.config.properties.len == 0) {
        try out.print("Note: {s} has no rules, so only panics are found.\n", .{file});
    }

    switch (opts.engine) {
        .native => {
            const r = try runNative(ctx, opts, &m, abs_path, file, false);
            return r.code;
        },
        .tlc => {
            const o = tla orelse {
                try out.print("tla-zig: the TLA+ translation failed: {s}\n", .{tla_error});
                try out.writeAll("Check this file with --engine native instead.\n");
                return 3;
            };
            const r = try runTlc(ctx, opts, o, abs_path, true);
            return r.code;
        },
        .both => {
            const o = tla orelse {
                try out.print("tla-zig: the TLA+ translation failed: {s}\n", .{tla_error});
                try out.writeAll("Check this file with --engine native instead.\n");
                return 3;
            };
            const n = try runNative(ctx, opts, &m, abs_path, file, true);
            if (n.code == 3) return 3;
            try out.writeAll("\nTLC on the TLA+ translation:\n");
            try out.flush();
            const t = try runTlc(ctx, opts, o, abs_path, false);
            if (t.code == 3) return 3;
            return compare(ctx, n, t);
        },
    }
}

fn moduleName(a: Allocator, file: []const u8) ![]const u8 {
    const stem = if (std.mem.endsWith(u8, file, ".zig")) file[0 .. file.len - 4] else file;
    var out: std.ArrayList(u8) = .empty;
    for (stem) |c| try out.append(a, if (std.ascii.isAlphanumeric(c)) c else '_');
    if (out.items.len == 0 or std.ascii.isDigit(out.items[0])) try out.insert(a, 0, 'M');
    return out.items;
}

fn writeTla(ctx: Ctx, dir: []const u8, o: translate.Output) !void {
    try Io.Dir.cwd().createDirPath(ctx.io, dir);
    const tla_path = try std.fs.path.join(ctx.a, &.{ dir, try std.fmt.allocPrint(ctx.a, "{s}.tla", .{o.module_name}) });
    const cfg_path = try std.fs.path.join(ctx.a, &.{ dir, try std.fmt.allocPrint(ctx.a, "{s}.cfg", .{o.module_name}) });
    try writeIfChanged(ctx, tla_path, o.tla);
    try writeIfChanged(ctx, cfg_path, o.cfg);
}

fn typeName(a: Allocator, m: *const model.Model, t: model.Type) ![]const u8 {
    return switch (t) {
        .bool => "bool",
        .int => |i| std.fmt.allocPrint(a, "{c}{d}", .{ @as(u8, if (i.signed) 'i' else 'u'), i.bits }),
        .comptime_int => "comptime_int",
        .enum_type => |e| m.enums[e].name,
        .struct_type => |x| m.structs[x].name,
        .optional => |o| std.fmt.allocPrint(a, "?{s}", .{try typeName(a, m, o.*)}),
        .array => |arr| std.fmt.allocPrint(a, "[{d}]{s}", .{ arr.len, try typeName(a, m, arr.child.*) }),
        .void => "void",
        .error_void => "!void",
        .error_value => "anyerror",
        .unknown => "?",
        .native_only => |n| n,
    };
}

fn explain(ctx: Ctx, m: *const model.Model, file: []const u8, tla_error: []const u8) !void {
    const out = ctx.out;
    const a = ctx.a;
    try out.print("{s}\n\nState ({d}):\n", .{ file, m.vars.len });
    for (m.vars) |v| {
        const init = if (v.init) |n| m.tree.getNodeSource(n) else "every value";
        try out.print("  {s}: {s} = {s}\n", .{ v.name, try typeName(a, m, v.ty), init });
    }
    if (m.init_fn != null) try out.writeAll("  (then `init` runs once per list of its arguments)\n");
    try out.print("\nActions ({d}):\n", .{m.actions.len});
    for (m.actions) |fi| {
        const f = m.fns[fi];
        var n: usize = 1;
        try out.print("  {s}(", .{f.name});
        for (f.params, 0..) |p, k| {
            if (k > 0) try out.writeAll(", ");
            try out.print("{s}: {s}{s}", .{ p.name, p.ptr.text(), try typeName(a, m, p.ty) });
            n = std.math.mul(usize, n, model.domainSize(m, p.ty)) catch std.math.maxInt(usize);
        }
        try out.print(") - {d} argument list{s}", .{ n, if (n == 1) "" else "s" });
        if (contains(m.config.strong_fair, f.name)) try out.writeAll(", strongly fair");
        if (contains(m.config.fair, f.name)) try out.writeAll(", fair");
        try out.writeAll("\n");
    }
    try out.print("\nRules checked in every state ({d}):\n", .{m.invariants.len});
    for (m.invariants) |fi| try out.print("  {s}()\n", .{m.fns[fi].name});
    if (m.skipped.len > 0) {
        try out.print("\nNever called ({d}):\n", .{m.skipped.len});
        for (m.skipped) |s| try out.print("  {s} - {s}\n", .{ s.name, s.reason() });
    }
    if (m.config.constraints.len > 0) {
        try out.writeAll("\nConstraints (the search stops where they are false):\n");
        for (m.config.constraints) |c| try out.print("  {s}()\n", .{c});
    }
    if (m.config.properties.len > 0) {
        try out.writeAll("\nTemporal properties:\n");
        for (m.config.properties) |p| switch (p.kind) {
            .leads_to => try out.print("  {s}() leads to {s}()\n", .{ p.p, p.q }),
            else => try out.print("  {s}: {s}()\n", .{ @tagName(p.kind), p.p }),
        };
    }
    if (tla_error.len == 0) {
        try out.writeAll("\nTLA+ translation: ok (--engine tlc and --engine both work)\n");
    } else {
        try out.print("\nTLA+ translation: not possible ({s})\nUse the native engine (the default).\n", .{tla_error});
    }
}

fn contains(list: []const []const u8, n: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, n)) return true;
    return false;
}

const EngineResult = struct { code: u8, summary: Summary = .{} };

fn cacheDir(ctx: Ctx, abs_path: []const u8) ![]const u8 {
    const base = if (ctx.env.get("XDG_CACHE_HOME")) |x|
        try std.fs.path.join(ctx.a, &.{ x, "tla-zig" })
    else if (ctx.env.get("HOME")) |h|
        try std.fs.path.join(ctx.a, &.{ h, ".cache", "tla-zig" })
    else
        try ctx.a.dupe(u8, ".tla-zig-cache");
    const h = std.hash.Wyhash.hash(0, abs_path);
    return std.fs.path.join(ctx.a, &.{ base, try std.fmt.allocPrint(ctx.a, "{x:0>16}", .{h}) });
}

fn runNative(ctx: Ctx, opts: Options, m: *const model.Model, abs_path: []const u8, file: []const u8, machine: bool) !EngineResult {
    const a = ctx.a;
    const out = ctx.out;
    const dir = try cacheDir(ctx, abs_path);
    try Io.Dir.cwd().createDirPath(ctx.io, dir);

    const tla_path = try std.fs.path.join(a, &.{ dir, "tla.zig" });
    const driver_path = try std.fs.path.join(a, &.{ dir, "driver.zig" });

    var driver: std.ArrayList(u8) = .empty;
    try driver.appendSlice(a,
        \\// Generated by tla-zig. Checks the model with the native engine.
        \\const std = @import("std");
        \\const tla = @import("tla");
        \\const model = @import("model");
        \\pub const panic = tla.panic;
        \\pub const debug = struct {
        \\    pub const handleSegfault = tla.handleSegfault;
        \\};
        \\pub fn main(init: std.process.Init) !u8 {
        \\    return tla.main(model, init, &.{
    );
    for (try m.anyVars(a)) |v| try driver.appendSlice(a, try std.fmt.allocPrint(a, " \"{s}\",", .{v}));
    try driver.appendSlice(a, " });\n}\n");

    // A small build.zig, so `zig build` caches the checker between runs.
    var escaped: std.ArrayList(u8) = .empty;
    for (abs_path) |c| {
        if (c == '\\' or c == '"') try escaped.append(a, '\\');
        try escaped.append(a, c);
    }
    const build_zig = try std.fmt.allocPrint(a,
        \\// Generated by tla-zig.
        \\const std = @import("std");
        \\pub fn build(b: *std.Build) void {{
        \\    const optimize = b.standardOptimizeOption(.{{}});
        \\    const tla = b.createModule(.{{ .root_source_file = b.path("tla.zig") }});
        \\    const model = b.createModule(.{{ .root_source_file = .{{ .cwd_relative = "{s}" }} }});
        \\    const exe = b.addExecutable(.{{ .name = "check", .root_module = b.createModule(.{{
        \\        .root_source_file = b.path("driver.zig"),
        \\        .target = b.graph.host,
        \\        .optimize = optimize,
        \\        .imports = &.{{ .{{ .name = "tla", .module = tla }}, .{{ .name = "model", .module = model }} }},
        \\    }}) }});
        \\    b.installArtifact(exe);
        \\}}
        \\
    , .{escaped.items});

    try writeIfChanged(ctx, tla_path, runtime_source);
    try writeIfChanged(ctx, driver_path, driver.items);
    try writeIfChanged(ctx, try std.fs.path.join(a, &.{ dir, "build.zig" }), build_zig);

    const prefix = try std.fs.path.join(a, &.{ dir, if (opts.release) "release" else "debug" });
    const bin_path = try std.fs.path.join(a, &.{ prefix, "bin", "check" });
    const build = std.process.run(a, ctx.io, .{
        .argv = &.{ opts.zig, "build", if (opts.release) "-Doptimize=ReleaseSafe" else "-Doptimize=Debug", "--prefix", prefix },
        .cwd = .{ .path = dir },
    }) catch |err| {
        try out.print("tla-zig: couldn't run `{s}` to build the checker: {t}\nInstall Zig or pass --zig <path>.\n", .{ opts.zig, err });
        return .{ .code = 3 };
    };
    if (!build.term.success()) {
        try out.print("tla-zig: building the checker for {s} failed:\n{s}{s}", .{ file, build.stdout, build.stderr });
        return .{ .code = 3 };
    }

    const max = try std.fmt.allocPrint(a, "{d}", .{opts.max_states});
    var argv: std.ArrayList([]const u8) = .empty;
    const timeout = try std.fmt.allocPrint(a, "{d}", .{opts.call_timeout});
    try argv.appendSlice(a, &.{ bin_path, "--name", file, "--max-states", max, "--call-timeout", timeout });
    if (opts.deadlock) try argv.append(a, "--deadlock");
    if (machine) try argv.append(a, "--machine");
    const res = try std.process.run(a, ctx.io, .{ .argv = argv.items });

    var summary: Summary = .{};
    var lines = std.mem.splitScalar(u8, res.stdout, '\n');
    var first = true;
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "@@tla-zig ")) {
            summary = parseMachine(line);
            continue;
        }
        if (!first) try out.writeAll("\n");
        try out.writeAll(line);
        first = false;
    }
    try writeStackTrace(out, res.stderr, dir);
    try out.flush();
    const code: u8 = switch (res.term) {
        .exited => |c| c,
        else => 3,
    };
    return .{ .code = code, .summary = summary };
}

/// Passes on the checker's stderr, keeping only the stack frames in the
/// user's code: the checker's own frames and the standard library's are noise.
fn writeStackTrace(out: *Io.Writer, stderr: []const u8, cache_dir: []const u8) !void {
    const marker = "\nZig stack trace of the panic:\n";
    const at = std.mem.indexOf(u8, stderr, marker) orelse {
        try out.writeAll(stderr);
        return;
    };
    try out.writeAll(stderr[0..at]);
    var kept: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, stderr[at + marker.len ..], '\n');
    var keep = false;
    var gpa_buf: [64 * 1024]u8 = undefined;
    var gpa = std.heap.FixedBufferAllocator.init(&gpa_buf);
    const a = gpa.allocator();
    while (lines.next()) |line| {
        if (isFrameHeader(line)) {
            keep = std.mem.indexOf(u8, line, cache_dir) == null and std.mem.indexOf(u8, line, "/lib/std/") == null;
        }
        if (!keep or line.len == 0) continue;
        kept.appendSlice(a, line) catch break;
        kept.append(a, '\n') catch break;
    }
    if (kept.items.len == 0) return;
    try out.writeAll("\nWhere it panicked:\n");
    try out.writeAll(kept.items);
}

fn isFrameHeader(line: []const u8) bool {
    const marker = std.mem.indexOf(u8, line, ": 0x") orelse return false;
    return std.mem.indexOf(u8, line[marker..], " in ") != null;
}

fn writeIfChanged(ctx: Ctx, path: []const u8, data: []const u8) !void {
    if (Io.Dir.cwd().readFileAlloc(ctx.io, path, ctx.a, .limited(16 * 1024 * 1024))) |old| {
        if (std.mem.eql(u8, old, data)) return;
    } else |_| {}
    try Io.Dir.cwd().writeFile(ctx.io, .{ .sub_path = path, .data = data });
}

fn parseMachine(line: []const u8) Summary {
    var s: Summary = .{};
    var it = std.mem.tokenizeScalar(u8, line["@@tla-zig ".len..], ' ');
    while (it.next()) |kv| {
        const eq = std.mem.indexOfScalar(u8, kv, '=') orelse continue;
        const k = kv[0..eq];
        const v = kv[eq + 1 ..];
        if (std.mem.eql(u8, k, "verdict")) s.verdict = v;
        if (std.mem.eql(u8, k, "name")) s.name = v;
        if (std.mem.eql(u8, k, "distinct")) s.distinct = std.fmt.parseInt(usize, v, 10) catch null;
        if (std.mem.eql(u8, k, "trace")) s.trace = std.fmt.parseInt(usize, v, 10) catch null;
    }
    return s;
}

fn runTlc(ctx: Ctx, opts: Options, o: translate.Output, abs_path: []const u8, standalone: bool) !EngineResult {
    const a = ctx.a;
    const out = ctx.out;
    const jar = opts.tlc_jar orelse {
        try out.writeAll(
            \\tla-zig: TLC needs tla2tools.jar. Download it from
            \\  https://github.com/tlaplus/tlaplus/releases
            \\and set TLA2TOOLS_JAR=/path/to/tla2tools.jar or pass --tlc-jar.
            \\
        );
        return .{ .code = 3 };
    };
    const dir = try std.fs.path.join(a, &.{ try cacheDir(ctx, abs_path), "tlc" });
    try writeTla(ctx, dir, o);
    const tla_file = try std.fmt.allocPrint(a, "{s}.tla", .{o.module_name});
    const cfg_file = try std.fmt.allocPrint(a, "{s}.cfg", .{o.module_name});
    // TLC names its working folder after the second it starts in, and unpacks
    // its modules into Java's temporary folder, so runs at the same time
    // would collide: give each run a folder of its own for both.
    var id: [8]u8 = undefined;
    ctx.io.random(&id);
    const states = try std.fmt.allocPrint(a, "states-{x}", .{&id});
    const states_path = try std.fs.path.join(a, &.{ dir, states });
    try Io.Dir.cwd().createDirPath(ctx.io, states_path);
    defer Io.Dir.cwd().deleteTree(ctx.io, states_path) catch {};
    const tmp = try std.fmt.allocPrint(a, "-Djava.io.tmpdir={s}", .{states});
    const res = std.process.run(a, ctx.io, .{
        .argv = &.{ opts.java, "-XX:+UseParallelGC", tmp, "-Xss32m", "-cp", jar, "tlc2.TLC", "-workers", "1", "-cleanup", "-metadir", states, "-config", cfg_file, tla_file },
        .cwd = .{ .path = dir },
    }) catch |err| {
        try out.print("tla-zig: couldn't run `{s}`: {t}. TLC needs Java 11 or later.\n", .{ opts.java, err });
        return .{ .code = 3 };
    };

    var s: Summary = .{ .verdict = "" };
    var trace: usize = 0;
    var initial_violation = false;
    var printing = false;
    var shown = false;
    var in_nested = false;
    var lines = std.mem.splitScalar(u8, res.stdout, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "Model checking completed. No error has been found.")) s.verdict = "pass";
        if (std.mem.startsWith(u8, line, "Error: Invariant ")) {
            s.verdict = "invariant";
            const rest = line["Error: Invariant ".len..];
            s.name = rest[0 .. std.mem.indexOfScalar(u8, rest, ' ') orelse rest.len];
        }
        if (std.mem.startsWith(u8, line, "Error: Deadlock reached")) s.verdict = "deadlock";
        if (std.mem.startsWith(u8, line, "Error: Temporal properties were violated")) s.verdict = "property";
        if (std.mem.indexOf(u8, line, "The first argument of Assert evaluated to FALSE") != null) s.verdict = "panic";
        if (std.mem.startsWith(u8, line, "\"tla-zig: this ") and std.mem.indexOf(u8, line, "check with --engine native") != null) s.limited = true;
        if (std.mem.indexOf(u8, line, " distinct states found")) |pos| {
            var start = std.mem.lastIndexOfScalar(u8, line[0..pos], ' ') orelse 0;
            if (line[start] == ' ') start += 1;
            s.distinct = std.fmt.parseInt(usize, line[start..pos], 10) catch null;
        }
        if (std.mem.startsWith(u8, line, "State ") and std.mem.indexOfScalar(u8, line, ':') != null) trace += 1;
        // TLC prints the state but no "State 1:" header and no counts here.
        if (std.mem.indexOf(u8, line, "is violated by the initial state") != null) initial_violation = true;

        if (std.mem.startsWith(u8, line, "Error:") or std.mem.startsWith(u8, line, "Model checking completed")) printing = true;
        if (std.mem.startsWith(u8, line, "Finished in") or std.mem.startsWith(u8, line, "The average outdegree") or
            std.mem.startsWith(u8, line, "Finished checking temporal") or std.mem.startsWith(u8, line, "Checking temporal") or
            std.mem.startsWith(u8, line, "Implied-temporal") or std.mem.startsWith(u8, line, "Progress(")) continue;
        if (std.mem.startsWith(u8, line, "Error: The error occurred when TLC was evaluating the nested")) {
            in_nested = true;
            continue;
        }
        if (in_nested) {
            if (std.mem.startsWith(u8, line, "expressions at") or (line.len > 0 and std.ascii.isDigit(line[0]))) continue;
            in_nested = false;
        }
        // Next to the native report, TLC's own trace is repetition: show
        // only what it concluded.
        if (!standalone and (std.mem.startsWith(u8, line, "State ") or std.mem.startsWith(u8, line, "/\\ ") or
            std.mem.startsWith(u8, line, "Error: The behavior") or std.mem.startsWith(u8, line, "Error: The following behavior") or
            std.mem.startsWith(u8, line, "Back to state"))) continue;
        if (!standalone and line.len > 0 and !std.mem.startsWith(u8, line, "Error:") and std.mem.indexOf(u8, line, "states generated") == null and
            !std.mem.startsWith(u8, line, "Model checking") and !std.mem.startsWith(u8, line, "The depth") and !std.mem.startsWith(u8, line, "\"")) continue;
        if (printing and line.len > 0) {
            try out.print("{s}\n", .{line});
            shown = true;
        }
    }
    if (s.verdict.len == 0) {
        try out.writeAll("tla-zig: TLC did not finish the check:\n");
        try out.writeAll(res.stdout);
        try out.writeAll(res.stderr);
        try out.print("The TLA+ files are in {s}\n", .{dir});
        return .{ .code = 3 };
    }
    if (!shown) try out.writeAll(res.stdout);
    s.trace = if (trace == 0 and initial_violation) 1 else trace;
    const code: u8 = if (s.limited) 2 else if (std.mem.eql(u8, s.verdict, "pass")) 0 else 1;
    return .{ .code = code, .summary = s };
}

fn compare(ctx: Ctx, n: EngineResult, t: EngineResult) !u8 {
    const out = ctx.out;
    const ns = n.summary;
    const ts = t.summary;
    var agree = std.mem.eql(u8, ns.verdict, ts.verdict);
    var detail: []const u8 = "";
    if (agree and std.mem.eql(u8, ns.verdict, "invariant") and !std.mem.eql(u8, ns.name, ts.name)) {
        // Both found a broken rule at the same depth; with several broken
        // rules the two may name different ones first.
        agree = ns.trace != null and ts.trace != null and ns.trace.? == ts.trace.?;
        detail = "they report different rules";
    }
    if (agree and std.mem.eql(u8, ns.verdict, "pass") and ns.distinct != ts.distinct) {
        agree = false;
        detail = "they found a different number of distinct states";
    }
    if (agree and (std.mem.eql(u8, ns.verdict, "invariant") or std.mem.eql(u8, ns.verdict, "panic") or std.mem.eql(u8, ns.verdict, "deadlock")) and ns.trace != null and ts.trace != null and ns.trace.? != ts.trace.?) {
        agree = false;
        detail = "their shortest counterexamples have different lengths";
    }
    if (std.mem.eql(u8, ns.verdict, "incomplete")) {
        try out.writeAll("\nThe native search did not finish, so the answers are not compared.\n");
        return 2;
    }
    if (ts.limited and !agree) {
        try out.writeAll("\nThe code goes deeper than its TLA+ translation, so the answers are not compared. The native engine's answer holds.\n");
        return if (n.code != 0) n.code else 2;
    }
    if (agree) {
        if (ns.distinct) |d| {
            if (std.mem.eql(u8, ns.verdict, "pass")) {
                try out.print("\nBoth engines agree: no error, {d} distinct states.\n", .{d});
            } else if (std.mem.eql(u8, ns.verdict, "invariant")) {
                try out.print("\nBoth engines agree: rule {s} is broken, after {?d} states.\n", .{ ns.name, ns.trace });
            } else if (std.mem.eql(u8, ns.verdict, "deadlock")) {
                try out.print("\nBoth engines agree: a deadlock, after {?d} states.\n", .{ns.trace});
            } else if (std.mem.eql(u8, ns.verdict, "panic")) {
                try out.print("\nBoth engines agree: the code panics, after {?d} states.\n", .{ns.trace});
            } else {
                try out.print("\nBoth engines agree: temporal property {s} is violated.\n", .{ns.name});
            }
        }
        return n.code;
    }
    try out.print(
        \\
        \\tla-zig bug: the native engine and TLC disagree ({s}).
        \\  native: {s} {s}, {?d} distinct states, trace of {?d} states
        \\  TLC:    {s} {s}, {?d} distinct states, trace of {?d} states
        \\Please report it with the model file.
        \\
    , .{
        if (detail.len > 0) detail else "different results",
        ns.verdict,
        ns.name,
        ns.distinct,
        ns.trace,
        ts.verdict,
        ts.name,
        ts.distinct,
        ts.trace,
    });
    return 3;
}

test {
    _ = model;
    _ = translate;
}
