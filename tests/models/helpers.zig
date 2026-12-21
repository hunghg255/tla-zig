const std = @import("std");
const Limit = 4;
pub const Mode = enum { idle, busy, broken };

pub var mode: Mode = .idle;
pub var jobs: u8 = 0;
pub var log: [3]u2 = @splat(0);

fn push(v: u2) void {
    var i: usize = 0;
    while (i < log.len) : (i += 1) {
        if (log[i] == 0) {
            log[i] = v;
            break;
        }
    } else {}
}

fn tryStart() !void {
    if (mode == .broken) return error.Broken;
    if (jobs >= Limit) return error.Full;
    jobs += 1;
    mode = .busy;
}

pub fn start() void {
    tryStart() catch {
        push(1);
        return;
    };
    push(2);
}

pub fn finish() void {
    if (jobs == 0) return;
    jobs -= 1;
    if (jobs == 0) mode = .idle;
}

pub fn crash() void {
    mode = switch (jobs) {
        0 => .idle,
        1...2 => .broken,
        else => mode,
    };
}

pub fn repair() void {
    switch (mode) {
        .broken => {
            mode = if (jobs > 0) .busy else .idle;
        },
        else => {},
    }
}

pub fn jobsBounded() bool {
    return jobs <= std.math.maxInt(u2) + 1;
}

pub fn idleMeansEmpty() bool {
    return mode != .idle or jobs == 0;
}
