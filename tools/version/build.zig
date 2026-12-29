const std = @import("std");

pub fn build(b: *std.Build) void {
    const tool = b.dependency("package_version", .{ .target = b.graph.host });
    const version = b.addRunArtifact(tool.artifact("zig-package-version"));
    version.setCwd(b.path("../.."));
    version.addPassthruArgs();
    version.has_side_effects = true;
    b.default_step.dependOn(&version.step);

    const tests = b.addTest(.{ .root_module = tool.module("package_version") });
    const check = b.step("test", "Check release fields and run the helper's tests");
    check.dependOn(&version.step);
    check.dependOn(&b.addRunArtifact(tests).step);
}
