# Zig Mermaid Viewer

A native, local-first Mermaid diagram viewer and typesetter in pure Zig.

## Component Sub-Libraries

The modular libraries specified in [`PLAN.md`](PLAN.md) are fully implemented within this repository and exported as independent submodules in `build.zig` for modular consumption:

| Planned Library | Implementation File(s) | Exported Module | Description |
| :--- | :--- | :--- | :--- |
| **`zig-graph`** | [`src/graph.zig`](src/graph.zig) | `graph` | Directed graphs, adjacency lists, topological sort, greedy Feedback Arc Set (FAS) cycle breaking |
| **`zig-font-metrics`** | [`src/font_metrics.zig`](src/font_metrics.zig), [`src/font_metrics_data.zig`](src/font_metrics_data.zig) | `font_metrics` | Headless text width measurement and multi-line wrapping with TrueType build generator ([`tools/gen_diagram_font_metrics.zig`](tools/gen_diagram_font_metrics.zig)) |
| **`zig-svg`** | [`src/svg.zig`](src/svg.zig) | `svg` | Deterministic, type-safe SVG element and attribute generator with semantic CSS classes |
| **`zig-mermaid-parser`** | [`src/flowchart_parser.zig`](src/flowchart_parser.zig), [`src/sequence_parser.zig`](src/sequence_parser.zig) | `flowchart_parser`, `sequence_parser` | Zero-dependency AST and parsers for Flowcharts and Sequence diagrams |
| **`zig-graph-layout`** | [`src/sequence_layout.zig`](src/sequence_layout.zig), [`src/sugiyama_layout.zig`](src/sugiyama_layout.zig) | `sequence_layout`, `sugiyama_layout` | 1D linear timeline solver and 5-stage Sugiyama layered layout engine (layering, crossing, coordinate assignment) |
| **`zig-mermaid`** | [`src/root.zig`](src/root.zig) | `mermaid`, `mermaid_viewer` | Unified facade offering high-level `renderDiagramToSvg(allocator, source)` |

## Architecture & Implementation Plan

See [`PLAN.md`](PLAN.md) for the comprehensive architectural specification, layout algorithms, SVG security constraints, and design decisions.
