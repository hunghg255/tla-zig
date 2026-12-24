//! Both pointers can point to the same place: the bug only shows then.
pub var cells: [2]u3 = .{ 3, 1 };

fn move(from: *u3, to: *u3) void {
    const total = from.* + to.*;
    to.* = total;
    from.* = 0;
}

pub fn act(from: u1, to: u1) void {
    move(&cells[from], &cells[to]);
}

pub fn nothing_is_lost() bool {
    return cells[0] + cells[1] == 4;
}
