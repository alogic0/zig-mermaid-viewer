# Zig Mermaid Viewer & Diagram Stack — Architecture & Implementation Plan

This plan describes a deterministic Mermaid rendering engine in pure Zig. Its parsers, layout engines, and SVG writer run offline in native and WebAssembly applications.

---

## 1. Guiding Principles & Architectural Rules

The diagram engine follows these design principles.

1. **Zig-First Ownership:**
   - Parsing, layout computation, geometry solving, and markup generation belong strictly to native Zig.
   - JavaScript is never used as a rendering library; it serves solely as an adapter for DOM insertion and browser events.
2. **Local-First & Offline:**
   - Zero runtime network requests, no remote CDNs, no npm dependencies, no telemetry.
3. **Dual-Target Parity (Wasm & Headless Native CLI):**
   - The same rendering core must compile to WebAssembly for browsers and to native code for command-line tools.
   - Text measurement and layout cannot rely on browser DOM APIs (such as `getBBox()` or `<canvas>`).
4. **Strict Security & Sanitization:**
   - Diagram output must be static, inert, self-contained SVG or visual markup.
   - Scripts, event handlers, `foreignObject`, external resource links, and dynamic CSS injection are strictly prohibited.
   - Browser hosts must validate generated SVG against their allowlist before inserting it into the DOM.
5. **Deterministic Builds & Size Budgeting:**
   - Bounded memory usage, explicit allocation, and strict WebAssembly size tracking.

---

## 2. Component Libraries Stack

Building a native Mermaid engine requires decomposing the functionality typically handled by bloated JavaScript libraries (`mermaid.js`, `dagre`, `d3`, `jison`) into small, focused, reusable Zig packages:

```text
┌─────────────────────────────────────────────────────────────┐
│                   zig-mermaid-viewer / CLI                  │
└──────────────────────────────┬──────────────────────────────┘
                               │
       ┌───────────────────────┴───────────────────────┐
       ▼                                               ▼
┌─────────────────────────────┐         ┌─────────────────────────────┐
│     zig-mermaid-parser      │         │       Host SVG policy       │
│  (Lexer, Parser, AST, Diag) │         │ (Strict SVG tree sanitizer) │
└──────────────┬──────────────┘         └─────────────────────────────┘
               │
       ┌───────┴───────────────────────┐
       ▼                               ▼
┌─────────────────────────────┐ ┌─────────────────────────────┐
│      zig-graph-layout       │ │      zig-font-metrics       │
│  (Sugiyama DAG & Sequence)  │ │ (Headless label dimensions) │
└──────────────┬──────────────┘ └──────────────┬──────────────┘
               │                               │
       ┌───────┴───────────────────────────────┘
       ▼
┌─────────────────────────────┐
│          zig-graph          │
│(Graph structures, FAS, topo)│
└──────────────┬──────────────┘
               │
               ▼
┌─────────────────────────────┐
│           zig-svg           │
│  (Deterministic SVG emitter)│
└─────────────────────────────┘
```

> [!NOTE] Implementation Architecture
> The planned component libraries above are implemented as modular internal sub-libraries inside `src/` and exported as named submodules in `build.zig` (`graph`, `font_metrics`, `svg`, `flowchart_parser`, `sequence_parser`, `sequence_layout`, `sugiyama_layout`). This keeps the package self-contained and easily embeddable while preserving clean architectural boundaries for future extraction into standalone Git repositories if required.

### 2.1. `zig-mermaid-parser` (Syntax & AST)
- **Role:** Parses Mermaid diagram source into an abstract syntax tree (AST).
- **Target Grammars:**
  - **Flowcharts / Graphs:** `graph TD/LR`, `flowchart TD/LR`, node definitions with shapes (`[...]`, `(...)`, `{(...)}`, `{{...}}`, `[[...]]`), directional links (`-->`, `---`, `-.->`, `==>`), link labels (`|text|`), subgraphs/clusters.
  - **Sequence Diagrams:** `sequenceDiagram`, participants/actors, messages (`->>`, `-->>`, `-x`, `--)`), activations (`activate`, `deactivate`, `+`, `-`), notes (`Note over`, `Note left/right of`), loops/alt blocks.
- **Diagnostics:** Byte-spanned error reporting so syntax errors gracefully fall back to escaped plain-text code blocks without crashing or corrupting the document.

### 2.2. `zig-graph` (Graph Data Structures & Algorithms)
- **Role:** Fundamental graph representations and algorithmic primitives.
- **Features:**
  - Directed graphs, multigraphs, and compound/hierarchical graphs (subgraphs).
  - **Cycle Breaking (Feedback Arc Set):** Greedy cycle-breaking or DFS back-edge reversal to transform general graphs into Directed Acyclic Graphs (DAGs) required for layered layout.
  - **Topological Sorting** & Strongly Connected Components (Tarjan's algorithm).
  - Vertex and edge attribute mappings (weights, minimum lengths, ranks).

### 2.3. `zig-font-metrics` (Headless Text Measurement)
- **Role:** Computes text label bounding boxes $(width, height)$ in headless environments without DOM `getBBox()` or canvas APIs.
- **Architecture (Build-Time Generator via TrueType):**
  - The build tool `tools/gen_diagram_font_metrics.zig` reads OpenType font tables to extract character widths and line metrics.
  - Parses a canonical neutral sans-serif font (e.g., Inter, Roboto, or Liberation Sans at 1000 units/em) at build time.
  - Emits a compact, static Zig source file (`src/font_metrics_data.zig`) with pre-computed advance widths for ASCII, Latin-1, and common technical symbols/arrows, plus vertical bounds (`ascent`, `descent`, `line_gap`).
  - Commit the generated tables so consumers can build without a font file.
- **Runtime Performance & Memory:**
  - $O(1)$ constant-time lookup via array index (`width += char_widths[cp] * scale`), with zero heap allocation, zero font parsing overhead, and zero font binaries embedded at runtime.
  - Total binary size in WebAssembly is **< 1 KB** (vs. 50–150 KB for an embedded font file).
  - Robust fallback rules for broad Unicode: full-width $1.0\text{em}$ for CJK ideographs, $1.0\text{em}$ for emojis, and $0.6\text{em}$ average fallback for unmapped codepoints.
  - Multi-line text wrapping and padding solver given a target maximum node width.

### 2.4. `zig-graph-layout` (Layout & Routing Engine)
- **Role:** Computes $(x, y)$ coordinates and routing paths for all diagram elements.
- **Architectural Decision (Two Specialized Engines):**
  Rather than forcing all diagram families into a heavy, general-purpose solver, layout is split into two specialized, modular engines:
  1. **Sugiyama Layered Graph Engine:** Dedicated to Flowcharts (`graph`, `flowchart`) and State diagrams (`stateDiagram-v2`).
  2. **1D Linear Timeline Solver:** Dedicated to Sequence diagrams (`sequenceDiagram`).

#### 2.4.1. The Sugiyama Engine (Layered Directed Graphs)
Implemented in 5 decoupled, testable pipeline stages:
1. **Cycle Removal (Greedy Feedback Arc Set):**
   - Eades et al. (1993) greedy heuristic running in linear time $O(|V| + |E|)$.
   - Categorizes nodes by `out_degree - in_degree` using contiguous index slices; reverses back-edges to produce a strict DAG.
2. **Layering / Rank Assignment:**
   - Initial implementation uses **Longest Path Layering** ($O(|V| + |E|)$ via topological sort).
   - Upgradable to **Network Simplex** (Gansner et al.) to minimize total edge length for compact layouts.
   - Inserts virtual/dummy nodes for edges spanning multiple ranks to serve as spline routing control points.
3. **Crossing Minimization (Barycenter Heuristic):**
   - Layer-by-layer alternating sweeps (top-down, then bottom-up, 4–6 iterations).
   - Computes neighbor barycenters and sorts ranks with `std.mem.sort`. Fast, deterministic, and eliminates ~90% of crossings.
4. **Coordinate Assignment (Brandes-Köpf 2001 Algorithm):**
   - Linear-time $O(|V| + |E|)$ coordinate assignment.
   - Runs 4 directional passes (top-left, top-right, bottom-left, bottom-right) and computes the median coordinate.
   - Centers nodes and straightens vertical edge segments cleanly. Operates in pure integer/fixed-point arithmetic with **zero external math/LP solver dependencies**.
5. **Edge Spline Routing:**
   - Fits smooth cubic Bézier splines (`M ... C ...`) through dummy node coordinates.
   - Calculates arrowhead angles and offsets for target node boundaries.

#### 2.4.2. Sequence Diagram Engine (Linear Timeline Solver)
- **X-axis (Lifelines):** Positions participant columns horizontally using `max(min_col_spacing, label_width + padding)`.
- **Y-axis (Messages & Events):** Advances time sequentially row by row. Each message advances $y$ by `row_spacing + label_height`.
- **Activations & Notes:** Tracks stacked activation intervals $[y_{\text{start}}, y_{\text{end}}]$ and places note boxes over or between lifelines.
- Compact, deterministic, and implementable in ~300–400 lines of Zig.

#### 2.4.3. Data Representation & Memory Model in Zig
- **Arena-Backed Lifecycle:** Every diagram layout runs in a single `std.heap.ArenaAllocator` created for that render pass. When SVG string emission finishes, the arena is freed in one operation—guaranteeing zero leaks and zero memory fragmentation.
- **Index-Based Dense Arrays:** Avoids pointer-heavy graphs (`*Node`, `*Edge`). Nodes and edges are stored as contiguous arrays indexed by `NodeId = u32` and `EdgeId = u32`:
  ```zig
  pub const Node = struct {
      width: f32,
      height: f32,
      rank: u16,
      order: u16,
      x: f32,
      y: f32,
      is_dummy: bool,
  };

  pub const Edge = struct {
      source: u32,
      target: u32,
      weight: u16,
      min_len: u16,
      reversed: bool,
  };
  ```
- Flat adjacency slices ensure high cache locality, minimal memory overhead (< 64 KB for typical diagrams), and easy WebAssembly compilation.

### 2.5. `zig-svg` (Deterministic SVG Emitter)
- **Role:** Produces clean, minimal, valid SVG strings.
- **Features:**
  - Direct emission of `<svg>`, `<g>`, `<path>`, `<rect>`, `<polygon>`, `<text>`, `<tspan>`, and `<marker>`.
  - Exact `viewBox` calculation and responsive scaling attributes.
  - Fixed semantic CSS classes (e.g., `zig-diagram-node`, `zig-diagram-edge`, `zig-diagram-label`) designed for viewer theme overrides (light/dark modes).

### 2.6. `svg_policy` (Sanitizer & Security Policy)
- **Role:** Validates generated SVG trees before DOM injection.
- **Features:**
  - Strict allowlist of permissible SVG tags (`svg`, `g`, `path`, `rect`, `circle`, `line`, `polyline`, `polygon`, `text`, `tspan`, `marker`, `defs`).
  - Strict allowlist of numeric geometric attributes (`x`, `y`, `width`, `height`, `d`, `viewBox`, `transform`, `stroke`, `fill`, `marker-end`).
  - Strict rejection of `<script>`, `<style>`, `foreignObject`, `xlink:href`, `<a>`, event handlers (`on*`), and unsafe protocols.

---

## 3. Implementation Roadmap

### Phase 1: Primitives & Headless Text Measurement
- **Step 1.1: Build-Time Metrics Generator (powered by TrueType):**
  - Read the character map and horizontal metrics from a TrueType font with `tools/gen_diagram_font_metrics.zig`.
  - Parse a standard sans-serif font to generate `src/font_metrics_data.zig` containing line metrics and direct lookup tables for ASCII, Latin-1, and common symbols.
  - Add `./build.sh update-font-metrics` build command.
- **Step 1.2: Runtime Font Metrics (`zig-font-metrics`):**
  - Implement $O(1)$ text width measurement, line-height calculation, and multiline word wrapping.
  - Add CJK and emoji width fallback heuristics.
- **Step 1.3: SVG Generation (`zig-svg`):**
  - Implement type-safe emitter for basic shapes, paths, text labels, and arrow markers.
- **Step 1.4: Graph Primitives (`zig-graph`):**
  - Implement directed graph structures, feedback arc set cycle breaking, and topological sort using dense index arrays.

### Phase 2: Sequence Diagrams (The Quick Win)
*Building sequence diagrams first validates the entire end-to-end pipeline (parser $\rightarrow$ font metrics $\rightarrow$ layout $\rightarrow$ SVG $\rightarrow$ sanitizer) with minimal algorithmic complexity before tackling Sugiyama DAG layout.*
- **Step 2.1: Sequence Diagram Parser:**
  - Support `sequenceDiagram`, participant declarations, messages (`->>`, `-->>`, `-x`), activations (`+`, `-`, `activate`, `deactivate`), and notes (`Note over`, `Note left/right of`).
- **Step 2.2: Sequence Layout Solver:**
  - Implement 1D linear timeline solver (lifelines, sequential row stepping, activation intervals).
- **Step 2.3: Sequence SVG Rendering:**
  - Render lifelines, directional message arrows, text labels, and note boxes into valid SVG.

### Phase 3: Flowcharts & Sugiyama Layered Layout
- **Step 3.1: Flowchart Syntax Parser:**
  - Implement `zig-mermaid-parser` subset for `graph TD/LR` and `flowchart TD/LR`: node IDs, shapes (`[...]`, `(...)`, `{(...)}`, `{{...}}`), edge types (`-->`, `---`, `-.->`, `==>`), and inline edge labels (`|text|`).
- **Step 3.2: Layering & Rank Assignment:**
  - Implement Greedy Cycle Removal (FAS) and Longest Path ranking with virtual dummy node insertion.
- **Step 3.3: Crossing Reduction:**
  - Implement layer-by-layer sweep with Barycenter heuristic sorting.
- **Step 3.4: Brandes-Köpf Coordinate Assignment & Bézier Routing:**
  - Implement 4-pass Brandes-Köpf algorithm to compute balanced node coordinates.
  - Generate cubic Bézier splines through dummy nodes.
- **Step 3.5: Compound Subgraphs / Clusters:**
  - Support `subgraph ... end` with recursive bounding box expansion and nested rank boundaries.

### Phase 4: Embedding in a host application
- **Step 4.1: Code Fence Interception:**
  - Pass the contents of fenced Mermaid code blocks to the renderer.
- **Step 4.2: SVG Sanitization Policy:**
  - Validate diagram SVG against the host document’s sanitization policy.
- **Step 4.3: Theme Integration:**
  - Define light and dark styles for the emitted CSS classes in the host stylesheet.
- **Step 4.4: Standalone Export:**
  - Verify standalone HTML export embedding without runtime JS.

### Phase 5: Verification, Benchmarking & Tooling
- Native CLI tests and snapshot comparisons.
- Compare rendered diagrams in headless Chromium.
- Track the size of the compiled WebAssembly module.

---

## 4. Key Architectural Decisions & Non-Functional Requirements

### 4.1. Pure SVG `<text>` vs. `<foreignObject>` (Security & Sanitization)
- **Decision:** Strictly prohibit `<foreignObject>` and HTML label embedding. Use pure SVG `<text>` with multi-line `<tspan>` elements.
- HTML inside SVG broadens the markup a host must validate. The engine computes wrapping in Zig and emits text and line breaks using `<text>` and `<tspan>`.

### 4.2. Theming Architecture: Semantic CSS Classes vs. Hardcoded Colors
- **Decision:** Emit semantic CSS classes and CSS custom properties (variables) rather than baking inline hex color attributes (`fill="#..."`, `stroke="#..."`) into SVG elements.
- Hosts can switch light, dark, and print styles with CSS. Semantic classes such as `zig-diagram-node-box`, `zig-diagram-edge-line`, and `zig-diagram-label` let them restyle an existing SVG.

### 4.3. Error Handling & Live Editor Typing (Fail-Closed Fallback)
- **Decision:** When syntax or layout errors occur, fail closed to pristine, escaped code blocks with line/column diagnostic annotations.
- Source in a live editor can be incomplete while the user types. On a rendering error, a host can display the escaped source in a code block until the next edit.

### 4.4. Bounded Resource Limits & DoS Protection
- **Decision:** Enforce hard compile-time and runtime resource limits:
  - `max_nodes = 512`
  - `max_edges = 1024`
  - `max_subgraphs = 64`
  - `max_crossing_sweeps = 8`
  - `max_diagram_bytes = 1024 * 1024` (1 MiB)
- **Rationale:** Graph layout algorithms (such as crossing minimization and cycle breaking) have worst-case combinatorial complexity. Strict limits protect the browser tab and prevent WebAssembly memory exhaustion, returning `error.DiagramTooComplex` when exceeded.

### 4.5. Viewport Sizing: Intrinsic 1:1 Scaling & Column Break-Out
- **Decision:** Render diagrams at their native, calculated dimensions without artificial width caps, allowing them to break out beyond the standard centered text column to use the full available viewport width:
  ```html
  <div class="zig-diagram-container">
    <svg class="zig-diagram-svg" viewBox="0 0 W H" width="W" height="H" ...>
  </div>
  ```
  ```css
  .zig-diagram-container {
    width: 100%;
    display: flex;
    justify-content: center;
    overflow-x: auto; /* Fallback safety net only */
  }
  .zig-diagram-svg {
    width: 100%;
    max-width: var(--diagram-natural-width); /* Native W in px */
    height: auto;
    display: block;
  }
  ```
- **Rationale:** 
  - **No Artificial Restriction:** On large or ultrawide screens (e.g., 1440p, 4K), diagrams are visual charts and should breathe freely. If the screen is wide enough to display a 1400px diagram, it renders at full 1:1 scale with zero scrollbars, zero clipping, and zero scaling.
  - **Column Break-Out:** While prose reading ergonomics favor a bounded text column (~960px), diagrams are permitted to break out to the full document/window width.
  - **Overflow as Fallback Only:** Horizontal scrolling is never an artificial constraint or the default experience; it acts strictly as an overflow safety net when a diagram's natural width genuinely exceeds the user's physical browser window (e.g., on small laptop displays or mobile viewports).
  - **Optional Fullscreen/Expand:** Support an unobtrusive expand action for massive architectural diagrams that exceed single-window boundaries.

### 4.6. Library Boundary & Package Distribution
- Distribute the diagram core as the independent Zig package `zig_mermaid`. Consumers can pin the package in their own `build.zig.zon`.
- The layout and rendering code can run in command-line tools, browser applications, and other Zig programs.

## Shared drawing output

The layout solvers expose `draw(.{ .allocator, .sink })`. The SVG writer and
`drawing.Builder` implement the same sink calls, keeping node shapes, edge
routing, sequence activations and label placement in one implementation.
`buildScene(.{ .allocator, .source, .limits })` captures a self-contained scene;
its copied labels, paths, points and semantic keys survive source/layout release.
The caller releases it with `Scene.deinit()`. `Scene.renderSvg(allocator)` replays
commands in their original order and returns allocator-owned markup.

Source-named flow nodes, subgraphs, lifelines and participants retain entity
identity across source reordering. Flow edges, sequence events and dangling
activation depths have positional identities. A primitive part number identifies
multiple shapes/labels within an entity. Consumers map these keys to their own
bounded DOM or graphics identities.

Source bytes, node/event counts, captured elements and copied data are explicitly
limited. A bounded allocator also caps parser/layout scratch, dummy-node growth
and scene arena overhead. Candidates are owned independently: an error discards
the candidate and leaves a previously accepted scene usable. Allocation-failure
checks cover every allocation in flowchart/sequence capture and SVG replay.
