//! Functions that call themselves: numbers that count down, a tree, a list,
//! two functions that call each other, and one that changes state.
const Node = struct { left: ?u2 = null, right: ?u2 = null };

pub var tree: [3]Node = @splat(.{});
pub var used: usize = 1;
pub var x: u3 = 0;
pub var y: u3 = 0;
pub var moves: u4 = 0;
pub var cells: [4]u2 = .{ 3, 1, 2, 0 };

fn gcd(a: u3, b: u3) u3 {
    if (b == 0) return a;
    return gcd(b, a % b);
}

fn fib(n: u3) u5 {
    return if (n < 2) n else fib(n - 1) + fib(n - 2);
}

fn even(n: u3) bool {
    return n == 0 or odd(n - 1);
}

fn odd(n: u3) bool {
    return n != 0 and even(n - 1);
}

fn hanoi(n: u2, from: u2, to: u2) void {
    if (n == 0) return;
    const other = 3 - from - to;
    hanoi(n - 1, from, other);
    moves += 1;
    hanoi(n - 1, other, to);
}

fn height(at: ?u2) u3 {
    const n = at orelse return 0;
    return 1 + @max(height(tree[n].left), height(tree[n].right));
}

fn insert(at: u2, new: u2) error{Full}!void {
    const node = &tree[at];
    if (node.left == null) {
        node.left = new;
    } else if (node.right == null) {
        node.right = new;
    } else return error.Full;
}

fn sort(xs: []u2) void {
    if (xs.len < 2) return;
    for (xs[1..]) |*v| {
        if (v.* < xs[0]) {
            const old = xs[0];
            xs[0] = v.*;
            v.* = old;
        }
    }
    sort(xs[1..]);
}

pub fn pick(a: u3, b: u3) void {
    x = gcd(a, b);
    y = if (even(a)) x else a;
}

pub fn grow(at: u1) !void {
    if (used == tree.len or at >= used) return;
    try insert(at, @intCast(used));
    used += 1;
}

pub fn play(n: u2) void {
    moves = 0;
    hanoi(n, 0, 2);
}

pub fn put_in_order() void {
    sort(&cells);
}

pub fn swap() void {
    const old = cells[0];
    cells[0] = cells[3];
    cells[3] = old;
}

pub fn gcd_divides() bool {
    return x == 0 or y % x == 0;
}

pub fn fib_is_small() bool {
    return fib(x) <= 13 and fib(gcd(x, y)) <= 13;
}

pub fn tree_is_low() bool {
    return height(0) <= used;
}

pub fn moves_are_odd() bool {
    return moves == 0 or moves % 2 == 1;
}
