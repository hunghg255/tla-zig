---
title: Bugs found in real code
summary: Four bugs in two-phase commit and Raft from TheAlgorithms/Zig, found in files checked unmodified, plus what checking real code taught tla-zig.
---

The [TheAlgorithms/Zig](https://github.com/TheAlgorithms/Zig) repository has a `tiger_style` folder with a two-phase commit and a Raft implementation, written with many `assert`s. They are vendored unmodified in [tests/realworld/](repo:tests/realworld/) under their MIT license. Every bug below comes with the exact run that triggers it, and you can reproduce each one with one command.

## Two-phase commit

`two_phase_commit.zig` has a `Coordinator` and some `Participant`s. The harness has one coordinator and three participants. Actions start the transaction, let each participant vote commit or abort, decide, time out, and tell participants the decision.

**With a polite network, it is correct.** Every message is delivered once and in order: 161 distinct states, no error.

```shell
tla-zig tests/realworld/tpc_check.zig
```

### A late vote crashes the coordinator

Let the network deliver a vote twice. If the second copy arrives after the coordinator has timed out and aborted, `recordVote` trips its precondition `assert(self.state == .preparing)`:

```text
$ tla-zig tests/realworld/tpc_duplicate_vote.zig
Error: duplicateVote(0) panicked: reached unreachable code
State 1: <Initial predicate>
State 2: <start()>
State 3: <vote(0, .commit)>
State 4: <timeout()>
State 5: <duplicateVote(0)> panics: reached unreachable code

Where it panicked:
two_phase_commit.zig:138:15 in recordVote
```

A late message is normal on a network. Here it takes the coordinator down. `recordVote` should return an error, as it already does for a vote it has seen, rather than assert.

### A missing vote is counted twice

`recordVote` accepts a vote of `.no_response` and counts it in `votes_received`, but the slot for that participant still says `.no_response`, which is what "not voted yet" looks like. So the participant can vote again, and the count passes the number of participants:

```text
$ tla-zig tests/realworld/tpc_no_response.zig
State 1: <Initial predicate>
State 2: <start()>
State 3: <vote(0, .commit)>
State 4: <vote(1, .commit)>
State 5: <silence(2)>
State 6: <vote(2, .commit)> panics: reached unreachable code
```

The panic is the postcondition `assert(self.votes_received <= self.participant_count)`.

## Raft

`raft_consensus.zig` has a `RaftNode` that can start an election, receive votes and become leader. Each node holds a log of 10,000 entries, so one state of three nodes is about 90,000 values. The file has no code to grant votes, so the harness does what Raft's RequestVote handler does: one vote per term, and step down on a higher term.

### A late reply crashes the new leader

With three nodes: node 0 starts an election, node 1 votes for it, and node 0 becomes leader with two votes out of three. Then the network delivers node 1's reply again. `receiveVote` trips `assert(self.state == .candidate)`:

```text
$ tla-zig tests/realworld/raft_late_vote.zig
State 1: <Initial predicate>
State 2: <elect(0)>
State 3: <vote(1, 0)>
State 4: <duplicate(1, 0)> panics: reached unreachable code
```

### Two leaders in the same term

This one breaks Raft's main safety property. `receiveVote` doesn't remember who voted, it only counts. With five nodes and a duplicate that arrives while the node is still a candidate:

```text
$ tla-zig --release tests/realworld/raft_double_vote.zig
Error: Invariant one_leader_per_term is violated.
State 1: <Initial predicate>
State 2: <elect(0)>
State 3: <elect(1)>
State 4: <vote(2, 0)>
State 5: <vote(3, 0)>
State 6: <vote(4, 1)>
State 7: <duplicate(4, 1)>
1984 states generated, 801 distinct states found, 340 states left on queue.
```

Nodes 0 and 1 both start an election for term 2. Node 0 gets votes from 2 and 3, and wins with three of five. Node 1 gets one real vote from node 4, and the same reply twice, which also makes three. Both nodes are leader in term 2. The fix is to keep the set of voters, not a count.

## What real code taught tla-zig

Checking these files also found bugs and gaps in tla-zig itself, all fixed since:

- **Large states.** 90,000 values per state overflowed the stack. States over 512 values are now stored as their difference from the state before.
- **Packed structs.** Standard library bit sets are packed structs, whose fields can't be taken by pointer. They are now read field by field.
- **A wrong report from TLC.** In an action, TLC explores both sides of `\/`, so the translation of `p >= 3 or voted[p] != null` evaluated `voted[3]` and reported an index error that Zig would never hit. Running both engines and comparing found it. Guards that can fail now translate to `IF`.
- **Everyday Zig.** `const assert = std.debug.assert;`, type aliases, functions inside enums, local pointers such as `const node = &nodes[i];` and fields set to `undefined` all translate to TLA+ now.
- **Size.** Reads through updated records used to repeat the whole update; the Raft translation went from 11.6 MB of TLA+ to 770 KB.

## Earlier checks

- Ports of DieHard, TwoPhase and MissionariesAndCannibals from [tlaplus/Examples](https://github.com/tlaplus/Examples) find the same distinct state counts as TLC on the original specs (14, 288, 61) and the same trace lengths. See [tests/tlaplus/](repo:tests/tlaplus/).
- The ring buffer from TheAlgorithms/Zig, checked against a plain queue: 5,856 states, no error. Four bugs planted by hand in it were each found in 3 to 5 steps.
