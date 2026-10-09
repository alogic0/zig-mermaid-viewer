const std = @import("std");

const release_version = "0.6.1";

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mermaid = b.addModule("mermaid", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    _ = b.addModule("mermaid_viewer", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const tests = b.addTest(.{ .root_module = mermaid });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run Mermaid viewer tests");
    test_step.dependOn(&run_tests.step);
}
