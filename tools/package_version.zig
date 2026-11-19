const std = @import("std");
const shared = @import("vendor/package_version/src/root.zig");
const FileSpec = shared.FileSpec;

pub const files = [_]FileSpec{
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

test "bundled version helper matches its SHA-256 manifest" {
    const Sha256 = std.crypto.hash.sha2.Sha256;
    const hex_len = Sha256.digest_length * 2;
    const manifest = @embedFile("vendor/package_version.SHA256SUMS");
    comptime var entries = std.mem.splitScalar(u8, std.mem.trimEnd(u8, manifest, "\r\n"), '\n');
    inline while (comptime entries.next()) |entry| {
        const path = comptime std.mem.cutPrefix(u8, entry[hex_len..], "  tools/") orelse
            @compileError("invalid entry in the package-version checksum manifest");
        var digest: [Sha256.digest_length]u8 = undefined;
        Sha256.hash(@embedFile(path), &digest, .{});
        errdefer std.debug.print("Checksum mismatch for tools/{s}\n", .{path});
        try std.testing.expectEqualStrings(entry[0..hex_len], &std.fmt.bytesToHex(digest, .lower));
    }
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
