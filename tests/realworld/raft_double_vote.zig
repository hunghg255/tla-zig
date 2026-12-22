//! Drives TheAlgorithms/Zig's tiger_style/raft_consensus.zig with five
//! nodes, one election round. The file has no code to grant votes, so `vote`
//! does what Raft's RequestVote handler does: one vote per term, step down on
//! a higher term.
//! The network may deliver a vote reply twice (only while the node is still a
//! candidate, which steps around raft_late_vote.zig's crash). `receiveVote`
//! doesn't remember who voted, so a duplicate counts twice and two nodes
//! lead the same term.
const raft = @import("raft_consensus.zig");

const n = 5;
pub var nodes: [n]raft.RaftNode = .{ raft.RaftNode.init(1, n), raft.RaftNode.init(2, n), raft.RaftNode.init(3, n), raft.RaftNode.init(4, n), raft.RaftNode.init(5, n) };

pub fn elect(c: u3) void {
    if (c >= n or nodes[c].state == .leader or nodes[c].current_term >= 2) return;
    nodes[c].startElection(0);
}

/// Node `v` answers candidate `c`'s RequestVote, and the reply arrives.
pub fn vote(v: u3, c: u3) void {
    if (v >= n or c >= n or v == c) return;
    const cand = &nodes[c];
    const voter = &nodes[v];
    if (cand.state != .candidate or cand.current_term < voter.current_term) return;
    if (cand.current_term > voter.current_term) voter.stepDown(cand.current_term);
    if (voter.voted_for != 0) return;
    voter.voted_for = cand.id;
    cand.receiveVote(voter.id, cand.current_term);
}

/// The reply of a vote `v` gave `c` arrives again.
pub fn duplicate(v: u3, c: u3) void {
    if (v >= n or c >= n or v == c) return;
    const cand = &nodes[c];
    if (cand.state != .candidate or nodes[v].voted_for != cand.id or nodes[v].current_term != cand.current_term) return;
    cand.receiveVote(nodes[v].id, cand.current_term);
}

/// Election safety: at most one leader per term.
pub fn one_leader_per_term() bool {
    for (nodes, 0..) |a, i| for (nodes[i + 1 ..]) |b| {
        if (a.state == .leader and b.state == .leader and a.current_term == b.current_term) return false;
    };
    return true;
}
