# zig-package-version

A Zig 0.17.0 library and CLI for synchronizing marked release versions. It owns
version validation, marker extraction/replacement, preflight and per-file atomic
writes with reverse rollback. Projects own their file lists and bump policy.

```sh
zig build install
zig-out/bin/zig-package-version --config versions.json
zig-out/bin/zig-package-version --config versions.json set 1.2.4
```

An example versions.json (paths are relative to the working directory):

```json
{"files":[
  {"path":"build.zig.zon","patterns":[{"prefix":"    .version = \"","suffix":"\","}]},
  {"path":"src/version.zig","patterns":[{"prefix":"pub const version = \"","suffix":"\";"}]}
]}
```

The first file is authoritative. Default/get checks synchronization and prints
the version. Set accepts canonical numeric MAJOR.MINOR.PATCH (0..65535 per part),
repairs differing valid versions and prepares every update before writing.
Status is 0 for success, 1 for usage, configuration or version/file errors.
No automatic bump, file discovery, Git operation or publication occurs.

For a typed standalone wrapper, import the public src/root.zig snapshot:

```zig
pub fn main(init: std.process.Init) !void {
    const status = try package_version.run(init, .{ .files = &files });
    if (status != 0) std.process.exit(status);
}
```

The package exports module `package_version`. Wire it with b.dependency and
root_module.addImport as shown in tests/package. Pure APIs include
validateVersion(text), extractVersion(contents, pattern), and
replaceVersion(allocator, Replacement); extraction borrows and replacement owns.
See DESIGN.md for exact matching, ownership, limits and rollback guarantees.

```sh
zig fmt --check build.zig build.zig.zon src tests
zig build test check --summary all
zig build test check -Doptimize=ReleaseSafe --summary all
cd tests/package
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
```

Source distributions include the MIT license and extraction provenance. Verify
SHA256SUMS, copy the archive to vendor/, run `zig fetch vendor/ARCHIVE.tar.gz`,
compare the printed hash with PACKAGE_INFO.json and pin that hash plus the
relative `file:vendor/ARCHIVE.tar.gz` URL in build.zig.zon. Test the actual
consumer from an empty global cache. Direct fetch uses a filesystem path.
The public source also carries the complete MIT notice so consumers that take
the source file alone retain its license. See RELEASING.md for preparation.
