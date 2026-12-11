# Project Instructions

## Git Repository per Folder

Each project and modular component library folder must be initialized as its own independent Git repository (`git init`). Do not nest Git repositories or combine separate sibling libraries into a single monolithic repository.

## Component Sub-Libraries in this Repository

The modular libraries specified in `PLAN.md` are implemented as internal modules in `src/` and exported as named submodules in `build.zig`:
- **zig-graph**: `src/graph.zig` (Directed graphs, adjacency lists, topological sort, greedy Feedback Arc Set cycle breaking) — exported as module `graph`.
- **zig-font-metrics**: `src/font_metrics.zig` & `src/font_metrics_data.zig` (Headless text width measurement, line metrics, TrueType build-time generator in `tools/gen_diagram_font_metrics.zig`) — exported as module `font_metrics`.
- **zig-svg**: `src/svg.zig` (Deterministic type-safe SVG element and attribute generator with semantic CSS classes) — exported as module `svg`.
- **zig-mermaid-parser**:
  - `src/flowchart_parser.zig`: Flowchart syntax parser, node shapes, directional links, link labels, subgraphs — exported as module `flowchart_parser`.
  - `src/sequence_parser.zig`: Sequence diagram syntax parser, participants, messages, activations, notes — exported as module `sequence_parser`.
  - `src/class_parser.zig`: Class declarations, members, associations and inheritance — exported as module `class_parser`.
  - `src/state_parser.zig`: Flat states, labels, start/end nodes and transitions — exported as module `state_parser`.
  - `src/er_parser.zig`: Entity attributes, keys and crow's-foot relationships — exported as module `er_parser`.
- **zig-graph-layout**:
  - `src/sequence_layout.zig`: 1D linear timeline solver for sequence diagrams — exported as module `sequence_layout`.
  - `src/sugiyama_layering.zig`: Longest path rank assignment & dummy node insertion.
  - `src/sugiyama_crossing.zig`: Barycenter crossing minimization sweeps.
  - `src/sugiyama_layout.zig`: 4-pass Brandes-Köpf coordinate assignment & cubic Bézier routing — exported as module `sugiyama_layout`.
- **Top-level Facade**: `src/root.zig` exports `renderDiagramToSvg` and aliases to all subcomponents — exported as modules `mermaid` and `mermaid_viewer`.

## Slice Commits

Implement work in reviewable, verified slices. After each slice passes its focused checks and tests, create a commit for that slice before beginning the next one. Keep unrelated changes and multiple slices out of the same commit.

## Commit Message Workflow

When creating a commit, first create a temporary file and write the complete commit message into that file. Then create the commit with `git commit -F path_to_temp_file`. Do not use `git commit -m`. Remove the temporary file after the commit succeeds.

Before committing a fix or feature:

1. Run `./build.sh version` and note the current package version.
2. Decide between a patch increment for a backward-compatible fix and a minor increment for a backward-compatible feature. Keep the current major component.
3. Never change the major component. Major-version changes are made only by the user. If a change would require a new major version, report that requirement and wait for the user to change the version before committing.
4. Run `./build.sh version set <new_sem_ver>` with the selected patch or minor version.
5. Include every version file updated by that command in the fix or feature commit.

## Temporary Files

Remove any temporary file when it is no longer needed using plain `rm path_to_temp_file`, without additional flags.

## Zig Version

Use `./build.sh` for normal local build and test commands. It selects the Zig version declared by `minimum_zig_version` in `build.zig.zon` and fails clearly when that compiler is unavailable.
