//! MissionariesAndCannibals from github.com/tlaplus/Examples: three
//! missionaries (people 0-2) and three cannibals (3-5) cross a river in a
//! boat for two. `solution` is false once everyone is across, so the trace
//! the checker reports is the solution.
pub const Bank = enum { east, west };

pub var boat: Bank = .east;
/// `on_east[p]`: person p is on the east bank.
pub var on_east: [6]bool = @splat(true);

fn isMissionary(p: usize) bool {
    return p < 3;
}

fn safe(east: bool) bool {
    var missionaries: u8 = 0;
    var cannibals: u8 = 0;
    for (on_east, 0..) |e, p| {
        if (e != east) continue;
        if (isMissionary(p)) missionaries += 1 else cannibals += 1;
    }
    return missionaries == 0 or cannibals <= missionaries;
}

/// Persons a and b cross together; a == b means one person alone.
pub fn cross(a: u3, b: u3) void {
    if (a > b or b >= 6) return;
    const from_east = boat == .east;
    if (on_east[a] != from_east or on_east[b] != from_east) return;
    on_east[a] = !from_east;
    on_east[b] = !from_east;
    if (!safe(true) or !safe(false)) {
        on_east[a] = from_east;
        on_east[b] = from_east;
        return;
    }
    boat = if (from_east) .west else .east;
}

pub fn solution() bool {
    for (on_east) |e| {
        if (e) return true;
    }
    return false;
}
