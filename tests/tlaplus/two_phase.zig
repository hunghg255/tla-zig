//! TwoPhase from github.com/tlaplus/Examples (specifications/
//! transaction_commit), Lamport and Gray's two-phase commit, with three
//! resource managers. The set of messages is one flag per message.
pub const Rm = enum { r1, r2, r3 };
pub const RmState = enum { working, prepared, committed, aborted };
pub const TmState = enum { init, committed, aborted };

pub var rm_state: [3]RmState = @splat(.working);
pub var tm_state: TmState = .init;
pub var tm_prepared: [3]bool = @splat(false);
pub var msg_prepared: [3]bool = @splat(false);
pub var msg_commit: bool = false;
pub var msg_abort: bool = false;

pub fn tmRcvPrepared(rm: Rm) void {
    const i = @backingInt(rm);
    if (tm_state != .init or !msg_prepared[i]) return;
    tm_prepared[i] = true;
}

pub fn tmCommit() void {
    if (tm_state != .init) return;
    for (tm_prepared) |p| {
        if (!p) return;
    }
    tm_state = .committed;
    msg_commit = true;
}

pub fn tmAbort() void {
    if (tm_state != .init) return;
    tm_state = .aborted;
    msg_abort = true;
}

pub fn rmPrepare(rm: Rm) void {
    const i = @backingInt(rm);
    if (rm_state[i] != .working) return;
    rm_state[i] = .prepared;
    msg_prepared[i] = true;
}

pub fn rmChooseToAbort(rm: Rm) void {
    const i = @backingInt(rm);
    if (rm_state[i] != .working) return;
    rm_state[i] = .aborted;
}

pub fn rmRcvCommitMsg(rm: Rm) void {
    if (!msg_commit) return;
    rm_state[@backingInt(rm)] = .committed;
}

pub fn rmRcvAbortMsg(rm: Rm) void {
    if (!msg_abort) return;
    rm_state[@backingInt(rm)] = .aborted;
}

/// TCommit's TCConsistent: no RM commits while another aborts.
pub fn consistent() bool {
    var any_committed = false;
    var any_aborted = false;
    for (rm_state) |s| {
        if (s == .committed) any_committed = true;
        if (s == .aborted) any_aborted = true;
    }
    return !(any_committed and any_aborted);
}
