//! Tests of the native engine as a library: `tla.check` inside `zig build test`.
const std = @import("std");
const tla = @import("tla");

test "domains" {
    try std.testing.expectEqualSlices(u2, &.{ 0, 1, 2, 3 }, tla.domain(u2));
    try std.testing.expectEqualSlices(i8, &.{ -3, -2, -1, 0, 1, 2, 3 }, tla.domain(i8));
    try std.testing.expectEqualSlices(i3, &.{ -4, -3, -2, -1, 0, 1, 2, 3 }, tla.domain(i3));
    try std.testing.expectEqual(@as(usize, 3), tla.domain(?bool).len);
    try std.testing.expectEqual(@as(usize, 9), tla.domain([2]?bool).len);
}

fn checkQuiet(comptime M: type, opts: tla.Options) !tla.Outcome {
    var buf: [64 * 1024]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    var o = opts;
    o.stats = false;
    return tla.check(M, std.testing.allocator, &w, o);
}

const Counter = struct {
    pub var count: u8 = 0;
    pub fn increment() void {
        count += 1;
    }
    pub fn small() bool {
        return count < 3;
    }
    pub fn at_most_three() bool {
        return count <= 3;
    }
    pub const tla_config = .{ .constraints = .{"small"} };
};

test "a constraint bounds the search" {
    const o = try checkQuiet(Counter, .{});
    try std.testing.expectEqual(tla.Verdict.pass, o.verdict);
    try std.testing.expectEqual(@as(usize, 3), o.distinct);
    // The model's state is restored afterwards.
    try std.testing.expectEqual(@as(u8, 0), Counter.count);
}

const Lost = struct {
    pub const Pc = enum { read, write, done };
    pub var pc: [2]Pc = @splat(.read);
    pub var tmp: [2]u8 = @splat(0);
    pub var counter: u8 = 0;

    pub fn step(t: u1) void {
        switch (pc[t]) {
            .read => {
                tmp[t] = counter;
                pc[t] = .write;
            },
            .write => {
                counter = tmp[t] + 1;
                pc[t] = .done;
            },
            .done => {},
        }
    }

    pub fn no_lost_update() bool {
        return !(pc[0] == .done and pc[1] == .done) or counter == 2;
    }
};

test "the shortest trace to a broken rule" {
    const o = try checkQuiet(Lost, .{});
    try std.testing.expectEqual(tla.Verdict.invariant, o.verdict);
    try std.testing.expectEqualStrings("no_lost_update", o.name);
    try std.testing.expectEqual(@as(usize, 5), o.trace_len);
}

const Job = struct {
    pub const Status = enum { queued, running, done };
    pub var status: Status = .queued;
    pub fn start() void {
        if (status == .queued) status = .running;
    }
    pub fn finish() void {
        if (status == .running) status = .done;
    }
    pub fn finishes() bool {
        return status == .done;
    }
    pub const tla_config = .{ .fair = .{ "start", "finish" }, .eventually = .{"finishes"} };
};

const LazyJob = struct {
    pub const Status = enum { queued, running, done };
    pub var status: Status = .queued;
    pub fn start() void {
        if (status == .queued) status = .running;
    }
    pub fn finish() void {
        if (status == .running) status = .done;
    }
    pub fn finishes() bool {
        return status == .done;
    }
    pub const tla_config = .{ .fair = .{"finish"}, .eventually = .{"finishes"} };
};

test "fairness decides eventually" {
    try std.testing.expectEqual(tla.Verdict.pass, (try checkQuiet(Job, .{})).verdict);
    const o = try checkQuiet(LazyJob, .{});
    try std.testing.expectEqual(tla.Verdict.property, o.verdict);
    try std.testing.expectEqualStrings("finishes", o.name);
}

const Flap = struct {
    pub const Server = enum { up, down };
    pub var server: Server = .up;
    pub var is_sent: bool = false;
    pub fn flap() void {
        server = if (server == .up) .down else .up;
    }
    pub fn send() void {
        if (server == .down or is_sent) return;
        is_sent = true;
    }
    pub fn delivers() bool {
        return is_sent;
    }
};

test "strong fairness survives an action that keeps being switched off" {
    const Weak = struct {
        pub const Server = Flap.Server;
        pub var server: Server = .up;
        pub var is_sent: bool = false;
        pub fn flap() void {
            server = if (server == .up) .down else .up;
        }
        pub fn send() void {
            if (server == .down or is_sent) return;
            is_sent = true;
        }
        pub fn delivers() bool {
            return is_sent;
        }
        pub const tla_config = .{ .fair = .{ "flap", "send" }, .eventually = .{"delivers"} };
    };
    const Strong = struct {
        pub const Server = Flap.Server;
        pub var server: Server = .up;
        pub var is_sent: bool = false;
        pub fn flap() void {
            server = if (server == .up) .down else .up;
        }
        pub fn send() void {
            if (server == .down or is_sent) return;
            is_sent = true;
        }
        pub fn delivers() bool {
            return is_sent;
        }
        pub const tla_config = .{ .fair = .{"flap"}, .strong_fair = .{"send"}, .eventually = .{"delivers"} };
    };
    try std.testing.expectEqual(tla.Verdict.property, (try checkQuiet(Weak, .{})).verdict);
    try std.testing.expectEqual(tla.Verdict.pass, (try checkQuiet(Strong, .{})).verdict);
}

const Undef = struct {
    pub var a: u2 = undefined;
    pub var b: bool = undefined;
    pub fn nothing() void {}
};

test "undefined state starts from every value" {
    const o = try checkQuiet(Undef, .{ .any_vars = &.{ "a", "b" } });
    try std.testing.expectEqual(@as(usize, 8), o.distinct);
}

test "expectPass" {
    try tla.expectPass(Job, .{ .stats = false });
    try std.testing.expectError(error.ModelCheckFailed, tla.expectPass(Lost, .{ .stats = false }));
}

const Pair = struct { a: u2, b: ?bool };

test "struct domains" {
    try std.testing.expectEqual(@as(usize, 12), tla.domain(Pair).len);
    try std.testing.expectEqual(@as(usize, 144), tla.domain([2]Pair).len);
}

const Buffer = struct {
    pub const Slots = struct { items: [2]u2, len: u2 };
    pub var buf: Slots = .{ .items = undefined, .len = 0 };
    pub fn push(x: u1) void {
        if (buf.len == 2) return;
        buf.items[buf.len] = x;
        buf.len += 1;
    }
    pub fn pop() void {
        if (buf.len == 0) return;
        buf.len -= 1;
    }
    pub fn fits() bool {
        return buf.len <= 2;
    }
};

test "struct state, with a field left undefined" {
    const o = try checkQuiet(Buffer, .{});
    try std.testing.expectEqual(tla.Verdict.pass, o.verdict);
}
