//! `for` over `xs[0..len]`, `xs[a..b]`, `&xs` and `a..b` with bounds that
//! change, with `|*x|`, several inputs, `break v` and labels.
const Entry = struct { key: u2, hits: u2 = 0 };

const Table = struct {
    entries: [3]Entry = @splat(.{ .key = 0 }),
    len: usize = 0,

    fn find(self: *const Table, key: u2) ?usize {
        return for (self.entries[0..self.len], 0..) |e, i| {
            if (e.key == key) break i;
        } else null;
    }

    fn touch(self: *Table, key: u2) bool {
        for (self.entries[0..self.len]) |*e| {
            if (e.key != key) continue;
            e.hits +|= 1;
            return true;
        }
        return false;
    }

    fn remove(self: *Table, at: usize) void {
        for (at + 1..self.len) |i| self.entries[i - 1] = self.entries[i];
        self.len -= 1;
        for (self.entries[self.len..]) |*e| e.* = .{ .key = 0 };
    }
};

pub var table: Table = .{};
pub var most: u2 = 0;

pub fn add(key: u2) error{ Full, Exists }!void {
    if (table.touch(key)) return error.Exists;
    if (table.len == table.entries.len) return error.Full;
    table.entries[table.len] = .{ .key = key };
    table.len += 1;
}

pub fn drop(key: u2) void {
    const at = table.find(key) orelse return;
    table.remove(at);
}

pub fn count() void {
    most = 0;
    const entries = table.entries;
    for (entries[0..table.len]) |e| most = @max(most, e.hits);
    for (&table.entries, entries) |*e, old| e.hits = old.hits / 2;
}

pub fn keys_differ() bool {
    const xs = table.entries;
    for (0..table.len) |i| {
        for (i + 1..table.len) |j| {
            if (xs[i].key == xs[j].key) return false;
        }
    }
    return true;
}

pub fn rest_is_clear() bool {
    for (table.entries[table.len..]) |e| {
        if (e.key != 0 or e.hits != 0) return false;
    }
    return true;
}
