//! A job that must eventually finish.
pub const Status = enum { queued, running, done };

pub var status: Status = .queued;

pub fn start() void {
    if (status != .queued) return;
    status = .running;
}

pub fn finish() void {
    if (status != .running) return;
    status = .done;
}

pub fn finishes() bool {
    return status == .done;
}

pub const tla_config = .{
    .eventually = .{"finishes"},
    .fair = .{"finish"},
};
