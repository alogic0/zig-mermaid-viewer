const std = @import("std");

const release_version = "0.14.4";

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

    // Keep the release tool out of the renderer's dependency graph.
    if (!b.isRoot()) return;
    const version = versionCommand(b);
    version.addArg("--");
    version.addPassthruArgs();
    b.step("version", "Read or set the package version").dependOn(&version.step);

    const check = versionCommand(b);
    check.addArg("test");
    check.expectStdOutEqual(release_version ++ "\n");
    b.step("test-package-version", "Check release fields and run the version helper tests").dependOn(&check.step);
}

fn versionCommand(b: *std.Build) *std.Build.Step.Run {
    const cmd = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "--build-file", "tools/version/build.zig" });
    if (b.graph.system_package_mode) {
        const hash = @import("tools/version/build.zig.zon").dependencies.package_version.hash;
        const ready = b.addCheckFile(b.path("tools/version/zig-pkg/" ++ hash ++ "/build.zig"), .{});
        ready.setName("Check offline release tool (run zig build version online first)");
        cmd.step.dependOn(&ready.step);
        cmd.addArgs(&.{ "--system", "tools/version/zig-pkg" });
    }
    cmd.setCwd(b.path("."));
    cmd.has_side_effects = true;
    return cmd;
}
