# Source distribution

Use the compiler in .zigversion. Run the README checks and independent package
caller in Debug and ReleaseSafe, then commit a clean tree. Prepare locally:

```sh
./tools/prepare-release.sh
```

The script archives clean HEAD with the manifest at the archive root and writes
the source tarball, SHA256SUMS and PACKAGE_INFO.txt under zig-out/dist/. Repeating
it at the same commit must produce identical bytes. Before sharing, extract the
archive independently and repeat provider/package checks. Verify notices and
actual consumer commands separately; dependency tests do not automatically prove
a caller's configured files or wrapper behavior.

Create an annotated vVERSION tag at the qualified commit. Share the three files
together; recipients verify the checksum and package hash using the README
procedure. No public remote or publication is implied by preparation. Keep an
existing tagged distribution unchanged and correct released defects in a new
version. Python 3 is used by acceptance tests, not by the compiled CLI/library.
