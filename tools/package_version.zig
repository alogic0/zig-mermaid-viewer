const std = @import("std");
const shared = @import("vendor/package_version/src/root.zig");
const FileSpec = shared.FileSpec;

const files = [_]FileSpec{
    .{
        .path = "build.zig.zon",
        .patterns = &.{.{ .prefix = "    .version = \"", .suffix = "\"," }},
    },
    .{
        .path = "build.zig",
        .patterns = &.{.{ .prefix = "const release_version = \"", .suffix = "\";" }},
    },
    .{
        .path = "src/root.zig",
        .patterns = &.{.{ .prefix = "pub const version = \"", .suffix = "\";" }},
    },
};

pub fn main(init: std.process.Init) !void {
    const status = try shared.run(init, .{ .files = &files });
    if (status != 0) std.process.exit(status);
}

test "configured version locations are synchronized" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    const primary = try std.Io.Dir.cwd().readFileAlloc(io, files[0].path, a, .limited(1024 * 1024));
    defer a.free(primary);
    const expected = try shared.extractVersion(primary, files[0].patterns[0]);
    try shared.validateVersion(expected);
    for (files[1..]) |file| {
        const text = try std.Io.Dir.cwd().readFileAlloc(io, file.path, a, .limited(1024 * 1024));
        defer a.free(text);
        for (file.patterns) |pattern| try std.testing.expectEqualStrings(expected, try shared.extractVersion(text, pattern));
    }
}
