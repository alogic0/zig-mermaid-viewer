# Package-version source

`package_version/` contains the source, license, and documentation from
[zig-package-version 0.1.0](https://github.com/alogic0/zig-package-version/tree/3b35ef146e0308b9aa0f61f27e95ae8c7f143a15)
for Zig 0.17.0. The accompanying NOTICE summarizes the source attribution.

Full source-archive SHA-256:
`99a7c40a038a22b77aca37672714572ff1bd5f792cd479a21ab2dec7e35ded2d`.
Zig package hash:
`package_version-0.1.0-18r-wXuWAACFwT-44Citt9hUNuohRTwJpPwWgrIfjOUg`.
The selected-file digests are in `package_version.SHA256SUMS`.

This source location preserves direct `zig run tools/package_version.zig` and
the existing build.sh compiler wrapper without a sibling checkout or runtime
download. The consumer owns its file/marker table and bump policy. Mechanism
fixes belong in the provider and are adopted through an explicit snapshot update.
The snapshot includes MIT/provenance notices; the source carries the full MIT
notice for source-only redistribution.

The shared writer also corrects the inherited umask permission loss: updates and
rollback restore the original permission bits before rename. No automatic bump
policy, Git operation or publication is introduced.

Run `./build.sh test-package-version -j2 --summary all` and repeat with
`-Doptimize=ReleaseSafe`. This verifies the selected source digests, shared unit
tests and the actual configured version fields. Before accepting a snapshot,
exercise get/set/mismatch/preflight/rollback behavior in disposable copies;
never use real project files for destructive acceptance fixtures.
