const std = @import("std");
const tla = @import("tla");

test "domains" {
    try std.testing.expectEqualSlices(u2, &.{ 0, 1, 2, 3 }, tla.domain(u2));
    try std.testing.expectEqualSlices(i8, &.{ -3, -2, -1, 0, 1, 2, 3 }, tla.domain(i8));
    try std.testing.expectEqual(@as(usize, 3), tla.domain(?bool).len);
}
