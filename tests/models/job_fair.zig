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

fn isDone() bool {
    return status == .done;
}

pub fn is_running() bool {
    return status == .running;
}

pub fn done() bool {
    return isDone();
}

pub const tla_config = .{
    .fair = .{ "start", "finish" },
    .eventually = .{"finishes"},
    .leads_to = .{.{ "is_running", "done" }},
};
