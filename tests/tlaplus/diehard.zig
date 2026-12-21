//! DieHard from github.com/tlaplus/Examples (specifications/DieHard):
//! with a 3 and a 5 gallon jug, measure exactly 4 gallons. The "bug" the
//! checker finds is the solution: the rule `not_solved` breaks.
pub var big: u8 = 0;
pub var small: u8 = 0;

pub fn fillSmallJug() void {
    small = 3;
}

pub fn fillBigJug() void {
    big = 5;
}

pub fn emptySmallJug() void {
    small = 0;
}

pub fn emptyBigJug() void {
    big = 0;
}

pub fn smallToBig() void {
    const new_big = @min(big + small, 5);
    small -= new_big - big;
    big = new_big;
}

pub fn bigToSmall() void {
    const new_small = @min(big + small, 3);
    big -= new_small - small;
    small = new_small;
}

pub fn type_ok() bool {
    return small <= 3 and big <= 5;
}

pub fn not_solved() bool {
    return big != 4;
}
