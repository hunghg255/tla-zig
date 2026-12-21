pub const Light = enum { red, green };
pub var light: Light = .red;

pub fn toggle() void {
    light = switch (light) {
        .red => .green,
        .green => .red,
    };
}

pub fn turns_green() bool {
    return light == .green;
}

pub fn stays_green() bool {
    return light == .green;
}

pub const tla_config = .{
    .fair = .{"toggle"},
    .always_eventually = .{"turns_green"},
    .eventually_always = .{"stays_green"},
};
