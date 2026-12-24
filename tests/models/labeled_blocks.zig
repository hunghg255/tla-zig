//! `blk: { ... break :blk v; }`, `break :outer`, `continue :outer`, and
//! loops that give a value with `break v` or `else`.
const E = error{ Full, Odd };

pub var grid: [2][2]u2 = .{ .{ 0, 0 }, .{ 0, 0 } };
pub var found: ?u1 = null;
pub var total: u4 = 0;

pub fn set(r: u1, c: u1, v: u2) void {
    grid[r][c] = blk: {
        if (v == 3) break :blk 0;
        const old = grid[r][c];
        defer total = 0;
        if (old > v) break :blk old - 1;
        break :blk v;
    };
}

pub fn find(v: u2) void {
    found = outer: for (grid, 0..) |row, r| {
        for (row) |x| {
            if (x == v) break :outer if (r == 0) 0 else 1;
        }
    } else null;
}

pub fn sum() void {
    var n: u4 = 0;
    rows: for (0..2) |r| {
        for (0..2) |c| {
            if (grid[r][c] == 0) continue :rows;
            if (grid[r][c] == 2 and r == 1) break :rows;
            n += grid[r][c];
        }
    }
    total = n;
}

fn slot(v: u2) E!u1 {
    return search: {
        const at = for (0..2) |i| {
            if (grid[0][i] == 0) break i;
        } else break :search error.Full;
        if (v == 1) {
            break :search error.Odd;
        }
        break :search @intCast(at);
    };
}

pub fn put(v: u2) E!u1 {
    const i = slot(v) catch |err| blk: {
        if (err == error.Full) return err;
        break :blk 1;
    };
    grid[0][i] = v;
    return i;
}

pub fn clear() void {
    done: {
        if (found == null) break :done;
        var i: u2 = 0;
        const last = while (i < 2) : (i += 1) {
            if (grid[1][i] != 0) break grid[1][i];
        } else 0;
        if (last == 1) break :done;
        grid[1] = .{ 0, 0 };
    }
    found = null;
}

pub fn sums_fit() bool {
    const max = max: {
        var m: u4 = 0;
        for (grid) |row| for (row) |x| {
            m += x;
        };
        break :max m;
    };
    return total <= 12 and max <= 12;
}
