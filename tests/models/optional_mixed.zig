//! Optional structs, unions and arrays of them, through functions and pointers.
const S = struct { a: u2 = 1, opt: ?u2 = null };
pub var o: ?S = .{};
pub var arr: [2]?S = @splat(null);
pub var u: ?union(enum) { x, y: ?u2 } = .x;
fn mk(w: u2) ?S {
    return if (w == 0) null else .{ .a = w };
}
fn pop() ?u2 {
    const w = o orelse return null;
    const v = w.a;
    o = null;
    return v;
}
pub fn a(k: u2) ?S {
    o = mk(k);
    return o;
}
pub fn b() void {
    const v = pop();
    if (v) |x| arr[0] = .{ .opt = x };
    if (v == null) u = .{ .y = null };
}
pub fn c(i: u1) void {
    const p = &arr[i];
    if (p.*) |*s| {
        if (s.opt) |*q| {
            q.* +%= 1;
        } else s.opt = 0;
    } else p.* = .{ .a = 3 };
}
pub fn d(x: ?S) !void {
    if (x != null and x.?.a == 2) {
        arr[1] = x;
        return error.E;
    }
}
pub fn e() void {
    if (u) |w| switch (w) {
        .x => u = .{ .y = 1 },
        .y => |q| u = if (q == null) null else .x,
    };
}
pub fn f() void {
    const n: u2 = if (arr[0]) |s| s.a else 0;
    if (o == null or o.?.a == n) o = .{ .a = n };
}
pub fn r() bool {
    return o == null or o.?.opt == null;
}
