//! Switches over numbers and bools without `else`: Zig knows they cover
//! every value. The last prong makes the only step that breaks the rule.
pub var pc: u2 = 0;
pub var on: bool = false;
pub var ends: u8 = 0;

pub fn flip() void {
    on = switch (on) {
        true => false,
        false => true,
    };
}

pub fn step() void {
    switch (pc) {
        0 => pc = 1,
        1, 2 => if (on) {
            pc += 1;
        },
        3 => {
            pc = 0;
            ends += 1;
        },
    }
}

pub fn never_ends_twice() bool {
    return ends < 2;
}
