//! A union as an argument, as a starting value left `undefined`, with a named
//! tag, and one that breaks a rule.
const Kind = enum(u8) { put = 4, del = 7, sync = 9 };

pub const Cmd = union(Kind) {
    put: u2,
    del: bool,
    sync: void,
};

pub var log: [2]Cmd = undefined;
pub var len: u2 = 0;
pub var sum: u4 = 0;

pub fn init(first: Cmd) void {
    log = .{ first, .sync };
}

pub fn append(c: Cmd) ?Kind {
    if (len == 2) return null;
    log[len] = c;
    len += 1;
    switch (c) {
        .put => |v| sum += v,
        .del => |all| if (all) {
            sum = 0;
        },
        .sync => {},
    }
    return c;
}

pub fn low_kind() bool {
    const k: Kind = log[0];
    return @backingInt(k) >= 4 and @backingInt(log[1]) <= 9;
}

pub fn small_sum() bool {
    return sum < 6;
}
