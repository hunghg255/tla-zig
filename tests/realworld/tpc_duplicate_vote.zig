//! As tpc_check.zig, and the network may deliver a vote twice. A vote that
//! arrives after the coordinator timed out and aborted trips
//! `assert(self.state == .preparing)` in `recordVote`.
const tpc = @import("two_phase_commit.zig");

pub const Choice = enum { commit, abort };

pub var coord: tpc.Coordinator = tpc.Coordinator.init(1, 3, 10);
pub var parts: [3]tpc.Participant = .{ tpc.Participant.init(0, 1), tpc.Participant.init(1, 1), tpc.Participant.init(2, 1) };
/// What each participant voted, once it has voted.
pub var voted: [3]?Choice = @splat(null);

pub fn start() void {
    if (coord.state != .init) return;
    coord.prepare(0);
}

/// Participant `p` votes. `prepare` always says commit; a participant
/// that wants out aborts on its own and votes abort.
pub fn vote(p: u2, choice: Choice) void {
    if (p >= 3 or coord.state != .preparing or voted[p] != null) return;
    switch (choice) {
        .commit => {
            const v = parts[p].prepare();
            coord.recordVote(p, v) catch return;
        },
        .abort => {
            parts[p].abortTransaction();
            coord.recordVote(p, .vote_abort) catch return;
        },
    }
    voted[p] = choice;
}

pub fn decide() void {
    if (coord.state != .preparing or !coord.allVotesReceived()) return;
    coord.decide() catch return;
}

pub fn timeout() void {
    if (!coord.isTimedOut(100)) return;
    coord.abort();
}

/// Participant `p` hears the decision.
pub fn learn(p: u2) void {
    if (p >= 3) return;
    switch (coord.state) {
        .committed => if (!parts[p].committed) parts[p].commitTransaction(),
        .aborted => if (!parts[p].aborted) parts[p].abortTransaction(),
        else => {},
    }
}

/// Atomic commitment: nobody commits while somebody aborts.
pub fn consistent() bool {
    var committed = false;
    var aborted = false;
    for (parts) |q| {
        if (q.committed) committed = true;
        if (q.aborted) aborted = true;
    }
    return !(committed and aborted);
}

/// The coordinator only commits when everybody voted commit.
pub fn commit_needs_all_votes() bool {
    if (coord.state != .committed) return true;
    for (voted) |v| if (v != .commit) return false;
    return true;
}

/// The network delivers participant `p`'s vote a second time, later.
pub fn duplicateVote(p: u2) void {
    if (p >= 3) return;
    const v = voted[p] orelse return;
    coord.recordVote(p, if (v == .commit) .vote_commit else .vote_abort) catch return;
}
