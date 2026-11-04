const std = @import("std");
const version = @import("root.zig");
const Config = struct { files: []const version.FileSpec };

pub fn main(init: std.process.Init) void {
    const status = run(init) catch |err| {
        var buffer: [1024]u8 = undefined;
        var output = std.Io.File.stderr().writer(init.io, &buffer);
        output.interface.print("package-version: {s}\n", .{@errorName(err)}) catch {};
        output.interface.flush() catch {};
        std.process.exit(1);
    };
    if (status != 0) std.process.exit(status);
}

fn run(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len < 3 or !std.mem.eql(u8, args[1], "--config")) {
        const help = args.len == 2 and std.mem.eql(u8, args[1], "--help");
        var buffer: [1024]u8 = undefined;
        var output = (if (help) std.Io.File.stdout() else std.Io.File.stderr()).writer(init.io, &buffer);
        try output.interface.writeAll("Usage: zig-package-version --config FILE.json [get | set MAJOR.MINOR.PATCH]\nThe first configured file is authoritative. Paths are relative to the current directory.\n");
        try output.interface.flush();
        return if (help) 0 else 1;
    }
    const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, args[2], a, .limited(1024 * 1024));
    const config = try std.json.parseFromSliceLeaky(Config, a, bytes, .{});
    return version.run(init, .{ .files = config.files, .args = args[3..] });
}
