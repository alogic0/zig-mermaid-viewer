const std = @import("std");

const release_version = "0.14.3";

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

    _ = b.addModule("drawing", .{
        .root_source_file = b.path("src/drawing.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Sub-libraries planned in PLAN.md exported for independent consumption
    _ = b.addModule("graph", .{
        .root_source_file = b.path("src/graph.zig"),
        .target = target,
        .optimize = optimize,
    });
    _ = b.addModule("font_metrics", .{
        .root_source_file = b.path("src/font_metrics.zig"),
        .target = target,
        .optimize = optimize,
    });
    _ = b.addModule("svg", .{
        .root_source_file = b.path("src/svg.zig"),
        .target = target,
        .optimize = optimize,
    });
    _ = b.addModule("flowchart_parser", .{
        .root_source_file = b.path("src/flowchart_parser.zig"),
        .target = target,
        .optimize = optimize,
    });
    _ = b.addModule("class_parser", .{
        .root_source_file = b.path("src/class_parser.zig"),
        .target = target,
        .optimize = optimize,
    });
    _ = b.addModule("er_parser", .{
        .root_source_file = b.path("src/er_parser.zig"),
        .target = target,
        .optimize = optimize,
    });
    _ = b.addModule("state_parser", .{
        .root_source_file = b.path("src/state_parser.zig"),
        .target = target,
        .optimize = optimize,
    });
    _ = b.addModule("sequence_parser", .{
        .root_source_file = b.path("src/sequence_parser.zig"),
        .target = target,
        .optimize = optimize,
    });
    _ = b.addModule("sequence_layout", .{
        .root_source_file = b.path("src/sequence_layout.zig"),
        .target = target,
        .optimize = optimize,
    });
    _ = b.addModule("sugiyama_layout", .{
        .root_source_file = b.path("src/sugiyama_layout.zig"),
        .target = target,
        .optimize = optimize,
    });

    const tests = b.addTest(.{ .root_module = mermaid });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run Mermaid viewer tests");
    test_step.dependOn(&run_tests.step);

    // Fetch the release tool only when building this repository directly.
    if (!b.isRoot()) return;
    const package_version = b.dependency("package_version", .{
        .target = b.graph.host,
        .optimize = optimize,
    });
    const updater = package_version.artifact("zig-package-version");
    const run_version = b.addRunArtifact(updater);
    run_version.setCwd(b.path("."));
    run_version.addPassthruArgs();
    run_version.has_side_effects = true;
    b.step("version", "Read or set the package version").dependOn(&run_version.step);

    const check_version = b.addRunArtifact(updater);
    check_version.setCwd(b.path("."));
    check_version.addArg("get");
    check_version.expectStdOutEqual(release_version ++ "\n");
    // The CLI reads the files listed in versions.zon on every check.
    check_version.has_side_effects = true;

    const version_tests = b.addTest(.{ .root_module = package_version.module("package_version") });
    const test_version = b.step("test-package-version", "Check release fields and run the version helper tests");
    test_version.dependOn(&check_version.step);
    test_version.dependOn(&b.addRunArtifact(version_tests).step);
    test_step.dependOn(test_version);
}
