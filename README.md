# Zig Mermaid Viewer

A pure Zig library for rendering Mermaid flowcharts, sequence diagrams, class diagrams, state diagrams, and entity relationship diagrams to SVG in native and WebAssembly applications. It supports a subset of each diagram’s syntax. Parsing, text measurement, and layout run offline.

## Build and test

Use Zig 0.17.1. From the repository root, run

```sh
./build.sh
./build.sh test --summary all
./build.sh test -Doptimize=safe --summary all
```

The wrapper checks the version declared in `build.zig.zon`. It uses `zig` from
`PATH` or the executable selected by `ZIG_EXE`. With the matching compiler,
you can also run `zig build test` directly.

## Use as a dependency

Set `MERMAID_PACKAGE_URL` to the GitHub source archive URL for the commit you
want to pin, then run this in your application.

```sh
zig fetch --save=mermaid "$MERMAID_PACKAGE_URL"
```

Add the module to your executable in `build.zig`.

```zig
const dep = b.dependency("mermaid", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("mermaid", dep.module("mermaid"));
```

Render a diagram and free the returned SVG with the same allocator.

```zig
const std = @import("std");
const mermaid = @import("mermaid");

test "render a flowchart" {
    const allocator = std.testing.allocator;
    const svg = try mermaid.renderDiagramToSvg(allocator, "graph LR\n A[Read] --> B[Process]");
    defer allocator.free(svg);
    try std.testing.expect(std.mem.indexOf(u8, svg, "<svg") != null);
}
```

## Component Sub-Libraries

Applications can also import individual modules from the package.

| Planned Library | Implementation File(s) | Exported Module | Description |
| :--- | :--- | :--- | :--- |
| **`zig-graph`** | [`src/graph.zig`](src/graph.zig) | `graph` | Directed graphs, adjacency lists, topological sort, greedy Feedback Arc Set (FAS) cycle breaking |
| **`zig-font-metrics`** | [`src/font_metrics.zig`](src/font_metrics.zig), [`src/font_metrics_data.zig`](src/font_metrics_data.zig) | `font_metrics` | Headless text width measurement and multi-line wrapping with TrueType build generator ([`tools/gen_diagram_font_metrics.zig`](tools/gen_diagram_font_metrics.zig)) |
| **`zig-svg`** | [`src/svg.zig`](src/svg.zig) | `svg` | Deterministic, type-safe SVG element and attribute generator with semantic CSS classes |
| Drawing scenes | [`src/drawing.zig`](src/drawing.zig) | `drawing` | Owned shapes, labels, and ordered commands for custom drawing backends |
| **`zig-mermaid-parser`** | [Flowchart](src/flowchart_parser.zig), [sequence](src/sequence_parser.zig), [class](src/class_parser.zig), [state](src/state_parser.zig), [ER](src/er_parser.zig) | `flowchart_parser`, `sequence_parser`, `class_parser`, `state_parser`, `er_parser` | Zero-dependency parsers for the supported diagram types |
| **`zig-graph-layout`** | [`src/sequence_layout.zig`](src/sequence_layout.zig), [`src/sugiyama_layout.zig`](src/sugiyama_layout.zig) | `sequence_layout`, `sugiyama_layout` | 1D linear timeline solver and 5-stage Sugiyama layered layout engine (layering, crossing, coordinate assignment) |
| **`zig-mermaid`** | [`src/root.zig`](src/root.zig) | `mermaid`, `mermaid_viewer` | Unified facade offering high-level `renderDiagramToSvg(allocator, source)` |

## Architecture & Implementation Plan

See [`PLAN.md`](PLAN.md) for the comprehensive architectural specification, layout algorithms, SVG security constraints, and design decisions.

## Owned drawing scenes

```zig
var scene = try mermaid.buildScene(.{
    .allocator = allocator,
    .source = "graph LR\n A[Read] --> B[Process]",
    .limits = .{ .max_nodes = 64, .drawing = .{ .max_elements = 512 } },
});
defer scene.deinit();
const svg_bytes = try scene.renderSvg(allocator);
defer allocator.free(svg_bytes);
```

Scenes copy labels, paths, points and semantic entity keys. They remain usable
after the source buffer and layout are released. `elements.items` exposes typed
rectangles, circles, polygons, lines, paths and labels; `commands.items` retains
paint order and group boundaries for export. For another drawing backend, use
`FlowchartLayout.draw(.{ .allocator = allocator, .sink = &sink })` or the same
method on `SequenceLayout`. Sinks copy borrowed values before returning; the
existing `SvgWriter` and public `drawing.Builder` provide reference implementations.

Use a fixed/budgeted allocator to cap total parsing, layout and scene memory.
`SceneLimits` also limits source bytes, nodes, links/events, captured elements and
copied data. On error no scene is returned and candidate allocations are released.
Named node/participant identities survive label edits and source reordering;
unnamed edge/event identities are positional. GUI hosts own stable compact key
mapping, marker namespaces, DOM admission, descriptions and interactive policy.

## Class diagrams

```mermaid
classDiagram
  direction LR
  class Shape
  class Circle {
    -float radius
    +area() float
  }
  Shape <|-- Circle
  Circle --> Renderer : draws
```

Declare a class with `class Name`, or introduce it as a relationship endpoint.
Class identifiers begin with an ASCII letter or underscore and may contain
digits. Add attributes and methods on separate lines in a brace block, or use
`Name : member`. Parentheses distinguish methods, and the renderer preserves
visibility prefixes, signatures, and return types as text. Class name, fields
and operations occupy separate measured compartments.

| Relationship | Supported syntax |
| --- | --- |
| Inheritance | `Parent <\|-- Child` or `Child --\|> Parent` |
| Directed association | `A --> B` or `B <-- A` |
| Undirected association | `A -- B` |

Each relationship can end with ` : label`. Use `direction TD`, `TB`, `BT`,
`LR` or `RL` to orient the graph. The parser reports an error for unsupported
constructs such as multiplicities, stereotypes, namespaces, styling directives
and additional relationship operators. Hosts can then show the original source.
The high-level SVG includes a title and escaped source description. The scene API
lets the host supply its own description with `Scene.renderSvgWithDescription`.
[Mermaid class diagram syntax](https://mermaid.js.org/syntax/classDiagram.html)

## State diagrams

```mermaid
stateDiagram-v2
  direction LR
  [*] --> Idle
  state "Reading file" as Reading
  Idle --> Reading : open
  Reading --> Reading : retry
  Reading --> [*] : done
```

Declare a flat state by ID alone, with `state Idle`, or as a transition
endpoint. Give it a display name with `state "Reading file" as Reading` or
`Reading : Reading file`. IDs begin with an ASCII letter or underscore and
may also contain digits. Each ID has one display name.

Directed transitions accept an optional label after a colon. Self-loops,
parallel transitions and cycles use the graph layout. The optional
`direction` statement accepts `TD`, `TB`, `BT`, `LR`, or `RL`.
`[*]` as a source creates a filled start circle. As a destination it creates
a separate end circle with a concentric dot. Each endpoint counts once toward
the node budget, and each transition counts toward the edge budget.

Composite and concurrent states, choice/fork/join nodes, notes, and style
directives reject the entire diagram so a host can show the source. The
standalone SVG includes a title and an escaped source description.
[Mermaid state diagram syntax](https://mermaid.js.org/syntax/stateDiagram.html)

## Entity relationship diagrams

```mermaid
erDiagram
  direction LR
  ACCOUNT ||--o{ INVOICE : receives
  INVOICE }|..o| "Billing contact" : "sent to"
  ACCOUNT {
    int id PK
    string(80) email UK "preferred contact"
  }
  INVOICE {
    int accountId FK
    date? paidOn
  }
```

Declare an entity on its own, in an attribute block, or at either end of a
relationship. Unquoted entity names may contain ASCII letters, digits,
underscores and hyphens, and start with a letter or underscore. Double quotes
accept spaces and Unicode text. A relationship takes a single-word label or a
quoted label after the colon. Each attribute row has a type and a name, and may
include comma-separated `PK`, `FK`, and `UK` keys and a quoted comment.
Types accept brackets, parentheses, and an optional trailing `?`. An attribute
name may start with `*` for a primary key.

| Left marker | Right marker | Instances |
| --- | --- | --- |
| `\|\|` | `\|\|` | Exactly one |
| `\|o` | `o\|` | Zero or one |
| `}\|` | `\|{` | One or more |
| `}o` | `o{` | Zero or more |

The glyph nearest each entity gives its maximum cardinality. A fork represents
many and a bar represents one. The next glyph gives its minimum, with a circle
for zero and a bar for one. Identifying relationships (`--`) use solid paths.
Non-identifying relationships (`..`) use the existing dashed edge class.
Parallel relationships attach at separate points. Each relationship counts
once toward the edge budget, including recursive relationships.

Use the same 14px Arial or Liberation Sans font stack for `.zig-diagram-er-name`
and `.zig-diagram-er-attribute` as for class compartments. The ER glyphs use
the existing edge and box paint classes. The host can namespace the standard
SVG definitions as for the other diagram types.

Direction and whole-line comments follow the graph syntax. Styling directives,
bracketed entity aliases and textual cardinality aliases reject the complete
diagram so the host can show its source. [Mermaid ER syntax](https://mermaid.js.org/syntax/entityRelationshipDiagram.html)

## Layout bounds and wrapping

Flowchart and sequence `LayoutOptions.max_label_width` defaults to 200 pixels.
Labels wrap at word boundaries and explicit line breaks. A word wider than the
limit remains intact, with its shape expanding to fit. Flow node heights,
sequence headers, note boxes and timeline rows use measured text heights.
Self-links route outside their node; parallel and opposite flow links receive
separate lanes with preserved directions/paint. Long logical edges emit one
label even when the solver inserts multiple dummy segments.
Horizontal layer gaps expand to fit edge-label widths, so labels between
parallel or cyclic node pairs remain clear of their node boxes.

Use the public layout solvers to select wrapping/lane spacing, then draw into
`drawing.Builder` for an owned scene. Options reject nonfinite/invalid sizes.
Source admission and caller allocator budgets remain separate from layout
quality. The regression workload includes long prose, cycles, self-links,
parallel links, multi-rank transitions and a 72-node graph inside a 2 MiB fixed
allocation budget; it is not a universal memory or throughput guarantee.

## Aligning a left-to-right flowchart

For a diagram that needs specific rows, give each node a center in pixels.
Each long link also needs a bend for every intermediate column. Ranks start
at zero. A positive `dx` moves a bend right from its column center.

```zig
var scene = try mermaid.buildScene(.{
    .allocator = allocator,
    .source = "flowchart LR\n A[Draft] --> B[Review]\n B --> C[Publish]\n A -.-> C",
    .flowchart_hints = .{
        .rows = &.{
            .{ .id = "A", .y = 85 },
            .{ .id = "B", .y = 45 },
            .{ .id = "C", .y = 85 },
        },
        .bends = &.{.{ .from = "A", .to = "C", .rank = 1, .y = 135, .dx = 10 }},
    },
});
defer scene.deinit();
```

Hints apply only to acyclic LR flowcharts without subgraphs, self-links or
parallel links. After editing a chart, stale IDs, missing or duplicate entries,
overlapping rows or bends outside their column leave automatic placement
intact. Centers must be finite, allow room above for the node and labels,
and stay within one million pixels. Within a column, leave at least four
pixels between shapes and bend points. Check the final routes visually,
as authored rows can still introduce crossings.

To detect fallback, call `try layout.applyHints(allocator, hints)` on a
freshly solved `FlowchartLayout`. It returns false without changing the
layout when a hint cannot be used. Allocation failures propagate as errors.

## Exporting a standalone SVG

For a file that opens directly in a browser, export any scene with a
visible heading and optional caption and legend. This example uses the
flowchart above.

```zig
const bytes = try scene.renderStandaloneSvg(allocator, .{
    .title = "Publication workflow",
    .caption = "Review is optional for drafts shared internally.",
    .description = "A draft may go straight to publication or pass through review.",
    .legend = &.{
        .{ .stroke = .solid, .label = "Standard" },
        .{ .stroke = .dotted, .label = "Optional shortcut" },
    },
});
defer allocator.free(bytes);
```

The SVG has an image role and an accessible title. Its description includes
the caption, supplied description and legend meanings. Use a nonempty title
and one nonempty label per selected stroke (`.solid`, `.dotted`, `.thick`).
The caller chooses which strokes to explain. Only the description can span
multiple lines. The export borrows the text during the call, escapes it,
and expands the canvas to fit the measured header and legend.

Standalone files include fixed CSS and use the default 14px scene font.
For hosts that supply styles or restrict SVG elements, use `scene.renderSvg`
or `scene.renderSvgWithDescription` to omit the stylesheet and header.

## Maintaining generated files

The checked-in text metrics come from Liberation Sans Regular. To regenerate
them with your own font file, run `./build.sh update-font-metrics LiberationSans-Regular.ttf`.
With no argument, the wrapper looks for that filename in the repository root
and then through Fontconfig. The generator records the font’s SHA-256 digest.
Changing the filename or directory produces identical output for the same font.

`zig build version` checks all three entries in `versions.zon` and prints the
package version. `zig build version -- set X.Y.Z` updates them together. CI
runs the check on each push and pull request. The equivalent wrapper commands
are `./build.sh version` and `./build.sh version set X.Y.Z`. `./build.sh test-package-version`
checks that their versions agree and runs the helper’s unit tests. These release checks run in
the separate build under `tools/version`. Run `./build.sh version` once while
online to fetch the pinned helper for later offline release checks. Regular
builds, renderer tests and applications importing the library skip the tool.
