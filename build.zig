const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // The native engine, for use from your own build: `@import("tla")`.
    const tla = b.addModule("tla", .{
        .root_source_file = b.path("src/runtime/tla.zig"),
        .target = target,
    });

    const exe = b.addExecutable(.{
        .name = "tla-zig",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(exe);

    const run_step = b.step("run", "Run tla-zig");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    // The TLA+ translation for the website's playground.
    const wasm = b.addExecutable(.{
        .name = "tla-zig",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/wasm.zig"),
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }),
            .optimize = if (optimize == .debug) .small else optimize,
        }),
    });
    wasm.entry = .disabled;
    wasm.rdynamic = true;
    // Following recursion takes more than the usual 1 MiB.
    wasm.stack_size = 32 * 1024 * 1024;
    const wasm_step = b.step("wasm", "Build the translation as WebAssembly, for the playground");
    wasm_step.dependOn(&b.addInstallArtifact(wasm, .{ .dest_dir = .{ .override = .{ .custom = "web" } } }).step);

    const test_step = b.step("test", "Run the unit tests");
    const exe_tests = b.addTest(.{ .root_module = exe.root_module });
    test_step.dependOn(&b.addRunArtifact(exe_tests).step);

    const runtime_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/runtime_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "tla", .module = tla }},
        }),
    });
    test_step.dependOn(&b.addRunArtifact(runtime_tests).step);
}
