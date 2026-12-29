# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.14.4] - 2026-12-29

### Fixed

- Offline renderer builds and downstream packages skip the release tool
  entirely. This avoids a Zig 0.17.1 crash when the tool was cached globally
  but absent from the directory supplied to `--system`.

## [0.14.3] - 2026-12-21

### Fixed

- Vertical flowchart branches reserve space for each label over its
  destination and leave a gap in the connector for the text.

## [0.14.2] - 2026-12-21

### Fixed

- Flowchart frames now fit their headings. Adjacent groups keep separate
  columns or rows even when one branch reaches the merge sooner.

## [0.14.1] - 2026-12-19

### Fixed

- Grouped flowcharts reserve space for headers and connecting labels. Rows
  are centered, and arrows meeting a rectangular node have separate tips.

## [0.14.0] - 2026-12-12

### Added

- Standalone SVG export for owned scenes with an accessible title, caption,
  description, optional stroke legend and built-in print styling.

## [0.13.0] - 2026-12-12

### Added

- Optional row and bend hints for left-to-right flowcharts. Incomplete or
  conflicting hints leave automatic placement intact.

## [0.12.0] - 2026-12-10

### Added

- Render ER diagrams with entity attributes, keys, comments, labeled identifying
  and non-identifying relationships, and crow's-foot cardinalities at both ends.

## [0.11.0] - 2026-12-10

### Added

- Bounded `stateDiagram-v2` rendering for flat states, display names, labeled
  transitions, self-loops, and distinct start and end symbols.

## [0.10.0] - 2026-12-10

### Added

- Offline class diagrams with measured attribute and method compartments,
  labeled associations, hollow inheritance arrowheads, and bounded scene
  generation. The standalone class SVG includes its title and source description.

## [0.9.5] - 2026-12-03

- Build and test with Zig 0.17.1 and the matching version helper.

## [0.9.4] - 2026-11-19

### Fixed

- Fetch the release-version tool from a pinned GitHub commit when building the
  repository. The tool reads the project’s version markers from `versions.zon`.

## [0.9.3] - 2026-11-19

### Fixed

- Read the required Zig version from the package manifest and locate the
  compiler through `PATH` or `ZIG_EXE`.
- Verify the bundled version helper with Zig’s SHA-256 implementation during
  `zig build test`. Keep the checksum-protected files in LF format on checkout.
- Rerun the version consistency check whenever any of the three version files
  changes.
- Record the source font’s SHA-256 digest in generated metrics so the output
  is reproducible across directories and filenames.

## [0.9.2] - 2026-11-03

### Fixed
- Adopt the shared package-version helper while retaining the selected fields
  and bump policy; preserve file permissions during updates and rollback.

## [0.9.1] - 2026-11-03

### Fixed
- Expand horizontal layer gaps to contain measured edge-label widths, keeping
  parallel and cycle labels visible between facing nodes in LR and RL diagrams.

## [0.9.0] - 2026-11-03

### Added
- Configurable word wrapping and measured node/header/note heights.
- Flowchart self-links and separate routes for parallel and opposite links.
- Workflow regression coverage for long labels, cycles and 72-node graphs.

### Fixed
- Emit each logical long-edge label once after dummy insertion.
- Keep sequence notes and self-message labels inside the scene bounds.
- Measure event rows and activation endpoints from one stored timeline.

## [0.8.3] - 2026-11-03

### Fixed
- Close the sender activation for a reply using the inline deactivation modifier.

## [0.8.2] - 2026-11-03

### Fixed
- Preserve original arrow direction and link paint after cycle breaking and dummy insertion.
- Attach bottom-to-top and right-to-left edges to their facing node ports.

## [0.8.1] - 2026-11-03

### Fixed
- Paint sequence activation bars before messages and notes so labels stay visible.

## [0.8.0] - 2026-11-03

### Added
- Shared typed drawing visitors for flowchart and sequence layouts.
- Owned, bounded scenes with copied geometry, labels and semantic identities.
- Scene-to-SVG replay using the same drawing calculations as direct export.
- A circle arrowhead definition for existing circle links.

### Fixed
- Release partially initialized layers and crossing snapshots on allocation failure.

## [0.1.0] - 2026-10-09

### Added
- Initial project architecture and implementation plan.
- Standalone build system and package version tool.
- Initial module root and verification pipeline.
