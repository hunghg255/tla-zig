//! Recursion that ends, but deeper than the TLA+ translation follows.
pub var x: u7 = 0;

fn half(n: u7) u7 {
    return if (n < 2) 0 else 1 + half(n - 2);
}

pub fn go() void {
    x = half(100);
}

pub fn small() bool {
    return x <= 50;
}
