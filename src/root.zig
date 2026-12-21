//! Zig Mermaid Viewer & Diagram Typesetter
//!
//! A native, local-first diagram rendering engine in pure Zig.
const std = @import("std");

pub const version = "0.14.3";

pub const font_metrics = @import("font_metrics.zig");
pub const Font = font_metrics.Font;

pub const drawing = @import("drawing.zig");
pub const Scene = drawing.Scene;
pub const ExportOptions = drawing.ExportOptions;
pub const svg = @import("svg.zig");
pub const SvgWriter = svg.SvgWriter;

pub const graph = @import("graph.zig");
pub const DirectedGraph = graph.DirectedGraph;

pub const sequence_parser = @import("sequence_parser.zig");
pub const SequenceDiagram = sequence_parser.SequenceDiagram;

pub const sequence_layout = @import("sequence_layout.zig");
pub const SequenceLayout = sequence_layout.SequenceLayout;

pub const flowchart_parser = @import("flowchart_parser.zig");
pub const FlowchartDiagram = flowchart_parser.FlowchartDiagram;
pub const class_parser = @import("class_parser.zig");
pub const ClassDiagram = class_parser.ClassDiagram;
pub const state_parser = @import("state_parser.zig");
pub const StateDiagram = state_parser.StateDiagram;
pub const er_parser = @import("er_parser.zig");
pub const ErDiagram = er_parser.ErDiagram;

pub const sugiyama_layering = @import("sugiyama_layering.zig");
pub const LayeredGraph = sugiyama_layering.LayeredGraph;

pub const sugiyama_crossing = @import("sugiyama_crossing.zig");
pub const minimizeCrossings = sugiyama_crossing.minimizeCrossings;

pub const sugiyama_layout = @import("sugiyama_layout.zig");
pub const FlowchartLayout = sugiyama_layout.FlowchartLayout;
pub const FlowchartHints = sugiyama_layout.FlowchartHints;

pub const DiagramError = error{
    EmptyDiagram,
    UnsupportedDiagramType,
    InvalidSyntax,
    OutOfMemory,
    WriteFailed,
};

/// High-level API: Takes raw Mermaid text source and produces clean, valid SVG markup.
pub fn renderDiagramToSvg(allocator: std.mem.Allocator, source: []const u8) DiagramError![]u8 {
    const trimmed = std.mem.trimStart(u8, source, " \t\r\n");
    if (trimmed.len == 0) return error.EmptyDiagram;

    const is_state = std.mem.startsWith(u8, trimmed, "stateDiagram-v2");
    const is_er = std.mem.startsWith(u8, trimmed, "erDiagram");
    if (is_state or is_er or std.mem.startsWith(u8, trimmed, "classDiagram")) {
        var scene = buildScene(.{ .allocator = allocator, .source = source }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.EmptyDiagram => return error.EmptyDiagram,
            else => return error.InvalidSyntax,
        };
        defer scene.deinit();
        return scene.renderSvgWithDescription(allocator, .{ .title = if (is_state) "State diagram" else if (is_er) "Entity relationship diagram" else "Class diagram", .text = source }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.WriteFailed => return error.WriteFailed,
        };
    } else if (std.mem.startsWith(u8, trimmed, "sequenceDiagram")) {
        var diag = sequence_parser.parse(allocator, trimmed) catch |err| switch (err) {
            error.EmptyDiagram => return error.EmptyDiagram,
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidHeader, error.InvalidSyntax, error.UnknownParticipant => return error.InvalidSyntax,
        };
        defer diag.deinit(allocator);

        var layout = sequence_layout.SequenceLayout.solve(allocator, &diag, .{}) catch |err| switch (err) {
            error.InvalidOptions, error.InvalidDiagram, error.LimitExceeded => return error.InvalidSyntax,
            error.EmptyDiagram => return error.EmptyDiagram,
            error.OutOfMemory => return error.OutOfMemory,
        };
        defer layout.deinit(allocator);

        return layout.renderSvg(allocator) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.WriteFailed => return error.WriteFailed,
        };
    } else if (std.mem.startsWith(u8, trimmed, "graph ") or std.mem.startsWith(u8, trimmed, "flowchart ")) {
        var diag = flowchart_parser.parse(allocator, trimmed) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
        };
        defer diag.deinit(allocator);

        var layout = sugiyama_layout.FlowchartLayout.solve(allocator, &diag, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.GraphHasCycles, error.InvalidOptions, error.InvalidDiagram, error.LimitExceeded => return error.InvalidSyntax,
        };
        defer layout.deinit(allocator);

        return layout.renderSvg(allocator) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.WriteFailed, error.NoSpaceLeft => return error.WriteFailed,
        };
    }

    return error.UnsupportedDiagramType;
}

pub const SceneLimits = struct {
    max_source_bytes: usize = 32 * 1024,
    max_nodes: usize = 128,
    max_edges: usize = 256,
    drawing: drawing.Limits = .{},
};

/// Build an owned scene. Use a bounded allocator to also cap parsing/layout
/// scratch and arena growth. Errors release the candidate without publishing it.
pub fn buildScene(input: struct {
    allocator: std.mem.Allocator,
    source: []const u8,
    limits: SceneLimits = .{},
    flowchart_hints: ?FlowchartHints = null,
}) !Scene {
    if (input.source.len > input.limits.max_source_bytes) return error.LimitExceeded;
    const source = std.mem.trimStart(u8, input.source, " \t\r\n");
    if (source.len == 0) return error.EmptyDiagram;
    const is_class = std.mem.startsWith(u8, source, "classDiagram");
    const is_state = std.mem.startsWith(u8, source, "stateDiagram-v2");
    const is_er = std.mem.startsWith(u8, source, "erDiagram");
    var sink = drawing.Builder.init(.{ .allocator = input.allocator, .limits = input.limits.drawing });
    errdefer sink.scene.deinit();
    if (std.mem.startsWith(u8, source, "sequenceDiagram")) {
        var diagram = try sequence_parser.parse(input.allocator, source);
        defer diagram.deinit(input.allocator);
        if (diagram.participants.items.len > input.limits.max_nodes or diagram.events.items.len > input.limits.max_edges) return error.LimitExceeded;
        var layout = try SequenceLayout.solve(input.allocator, &diagram, .{});
        defer layout.deinit(input.allocator);
        try layout.draw(.{ .allocator = input.allocator, .sink = &sink });
    } else if (is_class or is_state or is_er or std.mem.startsWith(u8, source, "graph ") or std.mem.startsWith(u8, source, "flowchart ")) {
        const limits: @import("graph_syntax.zig").Limits = .{ .max_nodes = input.limits.max_nodes, .max_edges = input.limits.max_edges };
        var diagram = if (is_class)
            try class_parser.parse(input.allocator, source, limits)
        else if (is_state)
            try state_parser.parse(input.allocator, source, limits)
        else if (is_er)
            try er_parser.parse(input.allocator, source, limits)
        else
            try flowchart_parser.parse(input.allocator, source);
        defer diagram.deinit(input.allocator);
        if (diagram.nodes.items.len == 0) return error.EmptyDiagram;
        if (diagram.nodes.items.len > input.limits.max_nodes or diagram.links.items.len > input.limits.max_edges) return error.LimitExceeded;
        var layout = try FlowchartLayout.solve(input.allocator, &diagram, .{});
        defer layout.deinit(input.allocator);
        if (!is_class and !is_state and !is_er) {
            if (input.flowchart_hints) |hints| _ = try layout.applyHints(input.allocator, hints);
        }
        try layout.draw(.{ .allocator = input.allocator, .sink = &sink });
    } else return error.UnsupportedDiagramType;
    return sink.scene;
}

test {
    _ = @import("font_metrics.zig");
    _ = @import("svg.zig");
    _ = @import("graph.zig");
    _ = @import("sequence_parser.zig");
    _ = @import("sequence_layout.zig");
    _ = @import("flowchart_parser.zig");
    _ = @import("sugiyama_layering.zig");
    _ = @import("sugiyama_crossing.zig");
    _ = @import("sugiyama_layout.zig");
}

test "root sanity check" {
    try std.testing.expect(version.len > 0);
}

test "renderDiagramToSvg end-to-end integration" {
    const seq_src =
        \\sequenceDiagram
        \\  Alice->>Bob: Hello Bob
        \\  Bob-->>Alice: Hi Alice
    ;
    const seq_svg = try renderDiagramToSvg(std.testing.allocator, seq_src);
    defer std.testing.allocator.free(seq_svg);
    try std.testing.expect(std.mem.indexOf(u8, seq_svg, "<svg") != null);
    try std.testing.expect(std.mem.indexOf(u8, seq_svg, "Hello Bob") != null);

    const flow_src =
        \\graph TD
        \\  A[Step 1] --> B{Step 2}
        \\  B -->|OK| C([Done])
    ;
    const flow_svg = try renderDiagramToSvg(std.testing.allocator, flow_src);
    defer std.testing.allocator.free(flow_svg);
    try std.testing.expect(std.mem.indexOf(u8, flow_svg, "<svg") != null);
    try std.testing.expect(std.mem.indexOf(u8, flow_svg, "Step 1") != null);
    try std.testing.expect(std.mem.indexOf(u8, flow_svg, "Done") != null);

    // Unsupported diagram returns error
    try std.testing.expectError(error.UnsupportedDiagramType, renderDiagramToSvg(std.testing.allocator, "gantt\n title Schedule"));
}

test "owned drawing scenes replay exact flowchart and sequence SVG" {
    for ([_][]const u8{
        "flowchart LR\n subgraph Pipeline [Build Pipeline]\n A[Compile] --> B{Check}\n end\n B --> C((Done))",
        "sequenceDiagram\n autonumber\n title Example\n participant Client\n participant Server\n Client->>+Server: Request\n Note over Server: Work\n Server-->>-Client: Reply\n Client->>Client: Self",
    }) |source| {
        const direct = try renderDiagramToSvg(std.testing.allocator, source);
        defer std.testing.allocator.free(direct);
        const mutable_source = try std.testing.allocator.dupe(u8, source);
        var scene = try buildScene(.{ .allocator = std.testing.allocator, .source = mutable_source });
        defer scene.deinit();
        @memset(mutable_source, 'x');
        std.testing.allocator.free(mutable_source);
        const replay = try scene.renderSvg(std.testing.allocator);
        defer std.testing.allocator.free(replay);
        try std.testing.expectEqualStrings(direct, replay);
        try std.testing.expect(scene.elements.items.len > 0);
        for (scene.elements.items, 0..) |element, i| {
            for (scene.elements.items[0..i]) |other| try std.testing.expect(!element.key.eql(other.key));
        }
    }
}

test "grouped flowcharts center branches and keep link text between visible frames" {
    const a = std.testing.allocator;
    for ([_][]const u8{ "TD", "BT", "LR", "RL" }) |direction| {
        const source = try std.mem.concat(a, u8, &.{
            "flowchart ", direction, "\n",
            \\subgraph apps [Applications]
            \\  A[Web] --> Q[Queue]
            \\  B[Desktop] --> Q
            \\  C[Mobile] --> Q
            \\end
            \\Q -->|Secure channel| D
            \\subgraph workers [Workers]
            \\  D["Distributor<br/>Region one"] --> E[East]
            \\  D --> W[West]
            \\end
        });
        defer a.free(source);
        var scene = try buildScene(.{ .allocator = a, .source = source });
        defer scene.deinit();

        var frames: [2]drawing.Rect = undefined;
        var count: usize = 0;
        var label: ?drawing.Text = null;
        for (scene.elements.items) |elem| {
            if (elem.key.entity.kind == .flow_subgraph and elem.shape == .rect) {
                const frame = elem.shape.rect;
                try std.testing.expect(frame.x >= 0 and frame.y >= 0);
                try std.testing.expect(frame.x + frame.width <= scene.width and frame.y + frame.height <= scene.height);
                frames[count] = frame;
                count += 1;
            }
            if (elem.key.entity.kind == .flow_edge and elem.shape == .text) label = elem.shape.text;
        }
        try std.testing.expectEqual(@as(usize, 2), count);
        try std.testing.expect(label != null);
        const t = label.?;
        try std.testing.expectEqualStrings("Secure channel", t.content);
        const forward = direction[0] == 'T' or direction[0] == 'L';
        const first = frames[@intFromBool(!forward)];
        const last = frames[@intFromBool(forward)];
        const font = Font.init(14);
        if (direction[1] == 'R' or direction[1] == 'L') {
            const half = font.stringWidth(t.content) / 2;
            try std.testing.expect(t.x - half > first.x + first.width and t.x + half < last.x);
        } else {
            const top = t.y - font.baselineOffset();
            try std.testing.expect(top > first.y + first.height and top + font.lineHeight() < last.y);
            for (frames) |frame| try std.testing.expectApproxEqAbs(scene.width / 2, frame.x + frame.width / 2, 0.01);
            try std.testing.expectApproxEqAbs(scene.width / 2, t.x, 0.01);
        }
    }
}

test "uneven subgraphs reserve their full titles and stay apart through the merge" {
    const a = std.testing.allocator;
    for ([_][]const u8{ "TD", "BT", "LR", "RL" }) |direction| {
        const source = try std.mem.concat(a, u8, &.{
            "flowchart ", direction, "\n",
            \\subgraph images["Images"]
            \\  A[Camera] --> B[Compress image]
            \\  B --> C[Image record]
            \\end
            \\subgraph notes["Regional access control and document review"]
            \\  D[Verify]
            \\end
            \\C --> F[Store]
            \\D --> F
        });
        defer a.free(source);
        var scene = try buildScene(.{ .allocator = a, .source = source });
        defer scene.deinit();
        var frames: [2]drawing.Rect = undefined;
        var count: usize = 0;
        for (scene.elements.items) |elem| {
            if (elem.key.entity.kind != .flow_subgraph) continue;
            switch (elem.shape) {
                .rect => |frame| {
                    try std.testing.expect(frame.x >= 0 and frame.y >= 0);
                    try std.testing.expect(frame.x + frame.width <= scene.width and frame.y + frame.height <= scene.height);
                    frames[count] = frame;
                },
                .text => |title| {
                    const frame = frames[count];
                    try std.testing.expect(title.x >= frame.x and title.x + Font.init(14).stringWidth(title.content) < frame.x + frame.width);
                    count += 1;
                },
                else => unreachable,
            }
        }
        try std.testing.expectEqual(2, count);
        if (direction[0] == 'T' or direction[0] == 'B') {
            try std.testing.expect(frames[0].x + frames[0].width < frames[1].x);
        } else {
            try std.testing.expect(frames[0].y + frames[0].height < frames[1].y);
        }
    }
}

test "vertical fork labels fit separate destination columns with visible arrow stems" {
    const a = std.testing.allocator;
    const font = Font.init(14);
    for ([_][]const u8{
        "graph TD\n subgraph Review\n A[Draft] --> B{Ready?}\n end\n",
        "graph BT\n B{Ready?}\n",
    }) |prefix| {
        const source = try std.mem.concat(a, u8, &.{
            prefix,
            \\B -->|Approved for publication| C[Publish]
            \\B -->|Needs another review| D[Revise]
        });
        defer a.free(source);
        var scene = try buildScene(.{ .allocator = a, .source = source });
        defer scene.deinit();
        var labels: [2]drawing.Text = undefined;
        var count: usize = 0;
        var destinations: usize = 0;
        var stems: usize = 0;
        for (scene.elements.items) |elem| {
            if (elem.key.entity.kind == .flow_edge and elem.shape == .path) {
                const path = elem.shape.path;
                if (std.mem.count(u8, path.d, "M ") == 2) {
                    try std.testing.expectEqualStrings("arrow", path.marker_end.?);
                    stems += 1;
                }
            }
            if (elem.shape != .text) continue;
            const t = elem.shape.text;
            if (elem.key.entity.kind == .flow_edge) {
                const half = font.stringWidth(t.content) / 2;
                try std.testing.expect(t.x >= half and t.x + half <= scene.width);
                if (count > 0) {
                    const prev = labels[count - 1];
                    try std.testing.expect(prev.x + font.stringWidth(prev.content) / 2 < t.x - half);
                }
                labels[count] = t;
                count += 1;
            } else if (std.mem.eql(u8, t.content, "Publish") or std.mem.eql(u8, t.content, "Revise")) {
                try std.testing.expectApproxEqAbs(labels[destinations].x, t.x, 0.01);
                destinations += 1;
            }
        }
        try std.testing.expectEqual(2, count);
        try std.testing.expectEqual(2, destinations);
        try std.testing.expectEqual(2, stems);
    }
}

test "class scenes measure compartments and point inheritance at the named parent" {
    const source =
        \\classDiagram
        \\ direction LR
        \\ class Shape
        \\ class Circle {
        \\   -float radius
        \\   +calculateCircumference(float factor) float
        \\ }
        \\ Shape <|-- Circle
        \\ Circle --> Renderer : draws & displays
        \\ Circle --> Renderer : updates
    ;
    var storage: [2 * 1024 * 1024]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&storage);
    var scene = try buildScene(.{ .allocator = fixed.allocator(), .source = source });
    defer scene.deinit();
    var parent: ?drawing.Rect = null;
    var child: ?drawing.Rect = null;
    var tip: ?[2]f32 = null;
    var dividers: usize = 0;
    for (scene.elements.items) |e| {
        if (e.shape == .rect and std.mem.eql(u8, e.key.entity.name, "Shape")) parent = e.shape.rect;
        if (e.shape == .rect and std.mem.eql(u8, e.key.entity.name, "Circle")) child = e.shape.rect;
        if (e.shape == .polygon) tip = e.shape.polygon[0];
        if (std.mem.eql(u8, e.class, "zig-diagram-edge-line zig-diagram-class-divider")) dividers += 1;
    }
    try std.testing.expect(parent != null and child != null and tip != null);
    try std.testing.expectEqual(parent.?.x, tip.?[0]);
    try std.testing.expectEqual(parent.?.y + parent.?.height / 2, tip.?[1]);
    try std.testing.expectEqual(@as(usize, 2), dividers);
    for (scene.elements.items) |e| {
        if (std.mem.eql(u8, e.class, "zig-diagram-label zig-diagram-class-member")) {
            const t = e.shape.text;
            try std.testing.expect(t.x >= child.?.x and t.x + Font.init(14).stringWidth(t.content) < child.?.x + child.?.width);
            try std.testing.expect(t.y > child.?.y and t.y < child.?.y + child.?.height);
        }
    }
    const a = std.testing.allocator;
    const rendered = try renderDiagramToSvg(a, source);
    defer a.free(rendered);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "role=\"img\"><title>Class diagram</title><desc>") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "draws &amp; displays</text>") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "marker-end=\"url(#arrow)\"") != null);
}

test "state scenes preserve endpoints, self transitions and escaped names" {
    const source =
        \\stateDiagram-v2
        \\ direction LR
        \\ [*] --> Reading
        \\ state "Reading <files>" as Reading
        \\ Reading --> Reading : retry
        \\ Reading --> [*] : done
    ;
    var storage: [2 * 1024 * 1024]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&storage);
    var scene = try buildScene(.{ .allocator = fixed.allocator(), .source = source });
    defer scene.deinit();
    var start: ?drawing.Circle = null;
    var end: ?drawing.Circle = null;
    var dot: ?drawing.Circle = null;
    var rect: ?drawing.Rect = null;
    var paths: usize = 0;
    for (scene.elements.items) |e| {
        switch (e.shape) {
            .circle => |circle| {
                if (std.mem.endsWith(u8, e.class, "state-start")) start = circle;
                if (std.mem.endsWith(u8, e.class, "state-end")) end = circle;
                if (std.mem.endsWith(u8, e.class, "state-end-dot")) dot = circle;
            },
            .rect => |state| rect = state,
            .path => |path| {
                try std.testing.expectEqualStrings("arrow", path.marker_end.?);
                paths += 1;
            },
            else => {},
        }
    }
    try std.testing.expectEqual(@as(usize, 3), paths);
    try std.testing.expect(start != null and end != null and dot != null and rect != null);
    try std.testing.expect(start.?.cx + start.?.r < rect.?.x);
    try std.testing.expect(rect.?.x + rect.?.width < end.?.cx - end.?.r);
    try std.testing.expectEqual(end.?.cx, dot.?.cx);
    try std.testing.expectEqual(end.?.cy, dot.?.cy);
    try std.testing.expect(dot.?.r < end.?.r);
    try std.testing.expect(end.?.outlined and !dot.?.outlined and !start.?.outlined);
    const a = std.testing.allocator;
    const rendered = try renderDiagramToSvg(a, source);
    defer a.free(rendered);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "role=\"img\"><title>State diagram</title><desc>") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, ">Reading &lt;files&gt;</text>") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, ">retry</text>") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "zig-diagram-state-end\" fill=\"none\" stroke=\"currentColor\"") != null);
}

test "source-named primitive identities survive source reordering and label changes" {
    var a = try buildScene(.{ .allocator = std.testing.allocator, .source = "graph TD\n A[One]\n B[Two]\n A --> B" });
    defer a.deinit();
    var b = try buildScene(.{ .allocator = std.testing.allocator, .source = "graph TD\n B[Updated]\n A[One]\n A --> B" });
    defer b.deinit();
    var matches: usize = 0;
    for (a.elements.items) |left| {
        if (left.key.entity.kind != .flow_node) continue;
        for (b.elements.items) |right| if (left.key.eql(right.key)) {
            matches += 1;
        };
    }
    try std.testing.expectEqual(@as(usize, 4), matches);
}

test "scene admission rejects empty unsupported and bounded inputs" {
    const a = std.testing.allocator;
    try std.testing.expectError(error.EmptyDiagram, buildScene(.{ .allocator = a, .source = " \n" }));
    try std.testing.expectError(error.EmptyDiagram, buildScene(.{ .allocator = a, .source = "graph TD\n" }));
    try std.testing.expectError(error.UnsupportedDiagramType, buildScene(.{ .allocator = a, .source = "gantt" }));
    try std.testing.expectError(error.EmptyDiagram, buildScene(.{ .allocator = a, .source = "erDiagram" }));
    try std.testing.expectError(error.EmptyDiagram, buildScene(.{ .allocator = a, .source = "classDiagram" }));
    const source = "graph TD\n A --> B";
    try std.testing.expectError(error.LimitExceeded, buildScene(.{ .allocator = a, .source = source, .limits = .{ .max_source_bytes = 1 } }));
    try std.testing.expectError(error.LimitExceeded, buildScene(.{ .allocator = a, .source = source, .limits = .{ .max_nodes = 1 } }));
    try std.testing.expectError(error.LimitExceeded, buildScene(.{ .allocator = a, .source = source, .limits = .{ .max_edges = 0 } }));
    try std.testing.expectError(error.LimitExceeded, buildScene(.{ .allocator = a, .source = source, .limits = .{ .drawing = .{ .max_elements = 1 } } }));
    try std.testing.expectError(error.LimitExceeded, buildScene(.{ .allocator = a, .source = source, .limits = .{ .drawing = .{ .max_data_bytes = 1 } } }));
    var bytes: [128]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&bytes);
    try std.testing.expectError(error.OutOfMemory, buildScene(.{ .allocator = fixed.allocator(), .source = source }));
}

fn sceneAllocationProbe(allocator: std.mem.Allocator) !void {
    for ([_][]const u8{
        "flowchart TD\n A{Check} -->|yes| B\n A -->|no| C",
        "flowchart TD\n subgraph apps\n A --> B\n end\n B -->|send| C",
        "graph TD\n A[A longer label with several words to wrap without losing any content] --> B{Two}\n B --> C\n A --> C\n D --> B\n A --> A\n A -->|second| B",
        "sequenceDiagram\n A->>+B: Hello\n Note over B: Work\n B-->>-A: Bye\n activate A",
    }) |source| {
        var scene = try buildScene(.{ .allocator = allocator, .source = source });
        defer scene.deinit();
        const output = scene.renderSvg(allocator) catch |err| switch (err) {
            error.WriteFailed => return error.OutOfMemory,
            else => return err,
        };
        defer allocator.free(output);
    }
}

test "scene capture and replay release every allocation after failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, sceneAllocationProbe, .{});
}

test "sequence activation primitives precede notes and message labels" {
    var scene = try buildScene(.{ .allocator = std.testing.allocator, .source = "sequenceDiagram\n A->>+B: Request\n Note over B: Keep this visible\n B-->>-A: Reply" });
    defer scene.deinit();
    var activation: ?usize = null;
    var note: ?usize = null;
    for (scene.elements.items, 0..) |element, index| {
        if (std.mem.eql(u8, element.class, "zig-diagram-activation")) activation = index;
        if (std.mem.eql(u8, element.class, "zig-diagram-note-box")) note = index;
    }
    try std.testing.expect(activation != null and note != null);
    try std.testing.expect(activation.? < note.?);
}

test "flow links retain original arrow direction through cycle breaking and inverted ranks" {
    const a = std.testing.allocator;
    for ([_][]const u8{ "TD", "BT", "LR", "RL" }) |direction| {
        const source = try std.fmt.allocPrint(a, "graph {s}\n A[One] --> B[Two]\n B --> A", .{direction});
        defer a.free(source);
        var diagram = try flowchart_parser.parse(a, source);
        defer diagram.deinit(a);
        var layout = try FlowchartLayout.solve(a, &diagram, .{});
        defer layout.deinit(a);
        var sink = drawing.Builder.init(.{ .allocator = a });
        defer sink.scene.deinit();
        try layout.draw(.{ .allocator = a, .sink = &sink });
        var links: usize = 0;
        for (sink.scene.elements.items) |element| {
            if (element.shape != .path) continue;
            const index = element.key.entity.index;
            const edge = layout.graph.edges.items[index];
            const link = diagram.links.items[index];
            const from = layout.graph.nodes.items[link.from];
            const horizontal = diagram.direction == .left_to_right or diagram.direction == .right_to_left;
            const forward = diagram.direction == .top_to_bottom or diagram.direction == .left_to_right;
            const sign: f32 = (if (forward) @as(f32, 1) else -1) * (if (edge.reversed) @as(f32, -1) else 1);
            const x = from.x + (if (horizontal) sign * from.width / 2 else 0);
            const y = from.y + (if (horizontal) 0 else sign * from.height / 2);
            var prefix: [128]u8 = undefined;
            const expected = try std.fmt.bufPrint(&prefix, "M {d:.1} {d:.1} C", .{ x, y });
            try std.testing.expect(std.mem.startsWith(u8, element.shape.path.d, expected));
            try std.testing.expectEqualStrings("arrow", element.shape.path.marker_end.?);
            links += 1;
        }
        try std.testing.expectEqual(@as(usize, 2), links);
    }
}

test "flowchart self-links parallel routes and long labels remain explicit" {
    const source =
        \\flowchart TD
        \\  Read[Read a detailed source document with enough words to exercise wrapping across several separate lines]
        \\  Check{Validate all required fields and decide whether this item is ready for the next processing stage}
        \\  Save[Save the final result]
        \\  Read -->|first pass| Check
        \\  Read -->|second pass| Check
        \\  Check -->|retry| Read
        \\  Check -->|repeat| Check
        \\  Check --> Save
        \\  Read -->|skip intermediate steps| Save
    ;
    const a = std.testing.allocator;
    var diagram = try flowchart_parser.parse(a, source);
    defer diagram.deinit(a);
    var layout = try FlowchartLayout.solve(a, &diagram, .{});
    defer layout.deinit(a);
    var scene = try buildScene(.{ .allocator = a, .source = source });
    defer scene.deinit();
    var labels: usize = 0;
    var first: ?[]const u8 = null;
    var second: ?[]const u8 = null;
    var edge_labels: usize = 0;
    for (scene.elements.items) |element| {
        if (element.key.entity.kind == .flow_node and std.mem.eql(u8, element.key.entity.name, "Read") and element.shape == .text) labels += 1;
        if (element.shape == .path and element.key.entity.kind == .flow_edge) {
            if (element.key.entity.index == 0) first = element.shape.path.d;
            if (element.key.entity.index == 1) second = element.shape.path.d;
        }
        if (element.shape == .text and std.mem.eql(u8, element.shape.text.content, "skip intermediate steps")) edge_labels += 1;
        if (element.shape == .text) {
            const t = element.shape.text;
            try std.testing.expect(t.x >= 0 and t.x <= scene.width and t.y >= 0 and t.y <= scene.height);
        }
    }
    try std.testing.expect(labels >= 2);
    try std.testing.expect(first != null and second != null and !std.mem.eql(u8, first.?, second.?));
    try std.testing.expectEqual(@as(usize, 1), edge_labels);
    const direct = try renderDiagramToSvg(a, source);
    defer a.free(direct);
    const replay = try scene.renderSvg(a);
    defer a.free(replay);
    try std.testing.expectEqualStrings(direct, replay);
    var loop = try buildScene(.{ .allocator = a, .source = "graph LR\n A[Only node] -->|again| A" });
    defer loop.deinit();
    try std.testing.expect(loop.elements.items[0].shape == .path);
    try std.testing.expectEqualStrings("arrow", loop.elements.items[0].shape.path.marker_end.?);
}

test "larger workflow layout has disjoint nodes bounded output and no lost edge labels" {
    const a = std.testing.allocator;
    var source = std.Io.Writer.Allocating.init(a);
    defer source.deinit();
    try source.writer.writeAll("graph LR\n");
    for (0..72) |i| try source.writer.print(" N{d}[Stage {d}]\n", .{ i, i });
    for (0..71) |i| try source.writer.print(" N{d} --> N{d}\n", .{ i, i + 1 });
    try source.writer.writeAll(" N0 -->|long transition| N71\n N30 --> N8\n N5 --> N5\n");
    const bytes = source.written();
    var diagram = try flowchart_parser.parse(a, bytes);
    defer diagram.deinit(a);
    var layout = try FlowchartLayout.solve(a, &diagram, .{});
    defer layout.deinit(a);
    for (layout.graph.nodes.items, 0..) |node, i| {
        if (node.is_dummy) continue;
        for (layout.graph.nodes.items[0..i]) |other| {
            if (other.is_dummy) continue;
            const overlap_x = @abs(node.x - other.x) < (node.width + other.width) / 2;
            const overlap_y = @abs(node.y - other.y) < (node.height + other.height) / 2;
            try std.testing.expect(!(overlap_x and overlap_y));
        }
    }
    var storage: [2 * 1024 * 1024]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&storage);
    var scene = try buildScene(.{ .allocator = fixed.allocator(), .source = bytes });
    defer scene.deinit();
    try std.testing.expect(std.math.isFinite(scene.width) and std.math.isFinite(scene.height));
    var count: usize = 0;
    for (scene.elements.items) |element| if (element.shape == .text and std.mem.eql(u8, element.shape.text.content, "long transition")) {
        count += 1;
    };
    try std.testing.expectEqual(@as(usize, 1), count);
    try std.testing.expect(scene.elements.items.len < 2048);
    try std.testing.expectError(error.InvalidOptions, FlowchartLayout.solve(a, &diagram, .{ .parallel_spacing = std.math.nan(f32) }));
}

test "sequence long labels notes and self messages fit their measured scene" {
    const source =
        \\sequenceDiagram
        \\ title A detailed title for a processing workflow with retries and explicit review
        \\ participant Reader as A reader reviewing a detailed source document before processing
        \\ participant Engine as A processing engine with a descriptive participant label
        \\ Reader->>+Engine: Please validate every required field and produce a complete readable report for review
        \\ Note left of Reader: This explanatory note contains enough words to wrap over several lines without escaping its box
        \\ Engine->>Engine: Repeat the local consistency check with all source fields before returning the final result
        \\ Note over Reader,Engine: The review covers both participants and should remain fully visible
        \\ Engine-->>-Reader: Here is a complete result with the original source data preserved
    ;
    var scene = try buildScene(.{ .allocator = std.testing.allocator, .source = source });
    defer scene.deinit();
    var note_lines: usize = 0;
    for (scene.elements.items) |element| switch (element.shape) {
        .rect => |r| try std.testing.expect(r.x >= 0 and r.y >= 0 and r.x + r.width <= scene.width + 0.1 and r.y + r.height <= scene.height + 0.1),
        .text => |t| {
            try std.testing.expect(t.x >= 0 and t.x <= scene.width and t.y >= 0 and t.y <= scene.height);
            if (std.mem.eql(u8, element.class, "zig-diagram-note-text")) note_lines += 1;
        },
        else => {},
    };
    try std.testing.expect(note_lines >= 4);
    const direct = try renderDiagramToSvg(std.testing.allocator, source);
    defer std.testing.allocator.free(direct);
    const replay = try scene.renderSvg(std.testing.allocator);
    defer std.testing.allocator.free(replay);
    try std.testing.expectEqualStrings(direct, replay);
}

test "ER scene cardinalities stay at their named entities after cycle breaking and long-edge routing" {
    const a = std.testing.allocator;
    const template =
        \\erDiagram
        \\ direction {s}
        \\ A ||--o{{ B : owns
        \\ B ||--o{{ C : stores
        \\ C |o..|{{ A : "revisits & updates"
        \\ A ||--o{{ B : audits
        \\ C }}o..o| C : checks
        \\ A {{ int id PK "key <A>" }}
    ;
    for ([_][]const u8{ "LR", "RL", "TB", "BT" }) |direction| {
        const source = try std.fmt.allocPrint(a, template, .{direction});
        defer a.free(source);
        var scene = try buildScene(.{ .allocator = a, .source = source });
        defer scene.deinit();
        var boxes: [3]drawing.Rect = undefined;
        for (scene.elements.items) |e| if (e.shape == .rect) {
            boxes[e.key.entity.name[0] - 'A'] = e.shape.rect;
        };
        // Each optional circle is 15 px from its entity face. Reversed
        // directions and inserted dummies must keep the source marker on C.
        const optional_entity = [5]usize{ 1, 2, 2, 1, 2 };
        var circles: [5]usize = @splat(0);
        var bars: [5]usize = @splat(0);
        var forks: [5]usize = @splat(0);
        var labels: [5]usize = @splat(0);
        var parallel_optional: [2]drawing.Circle = undefined;
        for (scene.elements.items) |e| {
            if (e.key.entity.kind != .flow_edge) continue;
            const index = e.key.entity.index;
            if (e.shape == .path) {
                try std.testing.expect(e.shape.path.marker_end == null);
                try std.testing.expectEqual(index == 2 or index == 4, std.mem.endsWith(u8, e.class, "edge-dotted"));
            } else if (e.shape == .circle) {
                const c = e.shape.circle;
                const box = boxes[optional_entity[index]];
                const dx = @max(@max(box.x - c.cx, c.cx - (box.x + box.width)), 0);
                const dy = @max(@max(box.y - c.cy, c.cy - (box.y + box.height)), 0);
                try std.testing.expectApproxEqAbs(@as(f32, 15), dx + dy, 0.01);
                circles[index] += 1;
                if (index == 0 or index == 3) parallel_optional[if (index == 0) @as(usize, 0) else 1] = c;
            } else if (std.mem.endsWith(u8, e.class, "er-one")) {
                bars[index] += 1;
            } else if (std.mem.endsWith(u8, e.class, "er-many")) {
                forks[index] += 1;
            } else if (e.shape == .text) labels[index] += 1;
        }
        try std.testing.expectEqualSlices(usize, &.{ 1, 1, 1, 1, 2 }, &circles);
        try std.testing.expectEqualSlices(usize, &.{ 2, 2, 2, 2, 1 }, &bars);
        try std.testing.expectEqualSlices(usize, &.{ 2, 2, 2, 2, 2 }, &forks);
        try std.testing.expectEqualSlices(usize, &.{ 1, 1, 1, 1, 1 }, &labels);
        try std.testing.expect(@abs(parallel_optional[0].cx - parallel_optional[1].cx) + @abs(parallel_optional[0].cy - parallel_optional[1].cy) >= 16);
        const rendered = try renderDiagramToSvg(a, source);
        defer a.free(rendered);
        try std.testing.expect(std.mem.indexOf(u8, rendered, "<title>Entity relationship diagram</title><desc>") != null);
        try std.testing.expect(std.mem.indexOf(u8, rendered, ">revisits &amp; updates</text>") != null);
        try std.testing.expect(std.mem.indexOf(u8, rendered, "&lt;A&gt;") != null);
    }
}

test "ER drawing budgets and fixed-buffer example" {
    const source = "erDiagram\nA { int id PK }\nA ||--o{ B : owns";
    try std.testing.expectError(error.LimitExceeded, buildScene(.{ .allocator = std.testing.allocator, .source = source, .limits = .{ .drawing = .{ .max_elements = 4 } } }));
    var storage: [2 * 1024 * 1024]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&storage);
    var scene = try buildScene(.{ .allocator = fixed.allocator(), .source = source });
    defer scene.deinit();
    try std.testing.expect(scene.elements.items.len > 10);
}

test "scene hints fall back together after an edit" {
    const a = std.testing.allocator;
    const hints: FlowchartHints = .{ .rows = &.{ .{ .id = "A", .y = 55 }, .{ .id = "B", .y = 225 } } };
    var scene = try buildScene(.{ .allocator = a, .source = "graph LR\n A --> B", .flowchart_hints = hints });
    defer scene.deinit();
    try std.testing.expect(scene.height > 225);
    const edited = "graph LR\n A --> B\n A --> C";
    var fallback = try buildScene(.{ .allocator = a, .source = edited, .flowchart_hints = hints });
    defer fallback.deinit();
    const actual = try fallback.renderSvg(a);
    defer a.free(actual);
    const expected = try renderDiagramToSvg(a, edited);
    defer a.free(expected);
    try std.testing.expectEqualStrings(expected, actual);
}

test "standalone SVG exports accessible labels and a measured legend without changing the scene" {
    const a = std.testing.allocator;
    var scene = try buildScene(.{ .allocator = a, .source = "graph LR\n A --> B\n B -.-> C\n C ==> D" });
    defer scene.deinit();
    const plain = try scene.renderSvg(a);
    defer a.free(plain);
    const options: ExportOptions = .{
        .title = "Inputs & outputs",
        .caption = "First < second",
        .description = "Use \"full\" mode.",
        .legend = &.{
            .{ .stroke = .solid, .label = "Normal" },
            .{ .stroke = .dotted, .label = "Optional" },
            .{ .stroke = .thick, .label = "</text><script>alert(1)</script>" },
        },
    };
    const result = try scene.renderStandaloneSvg(a, options);
    defer a.free(result);
    try std.testing.expect(std.mem.indexOf(u8, result, "role=\"img\"><title>Inputs &amp; outputs</title><desc>First &lt; second\nUse &quot;full&quot; mode.") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "dotted line means Optional.") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "<script>") == null);
    try std.testing.expect(std.mem.indexOf(u8, result, "class=\"zig-diagram-heading\">Inputs &amp; outputs</text>") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "class=\"zig-diagram-caption\">First &lt; second</text>") != null);
    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, result, "class=\"zig-diagram-legend-label\""));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, result, "class=\"zig-diagram-edge-line zig-diagram-edge-dotted\""));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, result, "class=\"zig-diagram-edge-line zig-diagram-edge-thick\""));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, result, "<svg "));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, result, "</svg>"));
    try std.testing.expectEqual(std.mem.count(u8, result, "<g "), std.mem.count(u8, result, "</g>"));
    const again = try scene.renderSvg(a);
    defer a.free(again);
    try std.testing.expectEqualStrings(plain, again);
    try std.testing.expect(std.mem.indexOf(u8, plain, "<style>") == null);
}

test "standalone header fits a long title and rejects invalid text or conflicting legend rows" {
    const a = std.testing.allocator;
    var scene = try buildScene(.{ .allocator = a, .source = "sequenceDiagram\n A->>B: Test" });
    defer scene.deinit();
    const title = "Measurements, trends and observations during a long baseline run";
    const result = try scene.renderStandaloneSvg(a, .{ .title = title });
    defer a.free(result);
    var fields = std.mem.splitSequence(u8, result, "viewBox=\"0 0 ");
    _ = fields.next();
    const bounds = fields.next() orelse return error.MissingViewBox;
    const width = try std.fmt.parseFloat(f32, std.mem.sliceTo(bounds, ' '));
    try std.testing.expect(width > Font.init(20).stringWidth(title) + 48);
    try std.testing.expect(std.mem.indexOf(u8, result, "class=\"zig-diagram-legend\"") == null);
    try std.testing.expectError(error.EmptyTitle, scene.renderStandaloneSvg(a, .{ .title = " " }));
    try std.testing.expectError(error.InvalidText, scene.renderStandaloneSvg(a, .{ .title = "OK", .description = "\xff" }));
    try std.testing.expectError(error.InvalidText, scene.renderStandaloneSvg(a, .{ .title = "OK", .caption = "invalid\nline" }));
    try std.testing.expectError(error.InvalidText, scene.renderStandaloneSvg(a, .{ .title = "OK", .legend = &.{.{ .stroke = .solid, .label = "\x00" }} }));
    try std.testing.expectError(error.InvalidLegend, scene.renderStandaloneSvg(a, .{ .title = "OK", .legend = &.{ .{ .stroke = .dotted, .label = "A" }, .{ .stroke = .dotted, .label = "B" } } }));
}

fn standaloneProbe(allocator: std.mem.Allocator, scene: *const Scene) !void {
    const bytes = scene.renderStandaloneSvg(allocator, .{
        .title = "Steps",
        .caption = "Read the links",
        .legend = &.{.{ .stroke = .thick, .label = "Priority" }},
    }) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => return err,
    };
    defer allocator.free(bytes);
}

test "standalone export releases allocations on every failure" {
    const a = std.testing.allocator;
    var scene = try buildScene(.{ .allocator = a, .source = "graph LR\n A ==> B" });
    defer scene.deinit();
    try std.testing.checkAllAllocationFailures(a, standaloneProbe, .{&scene});
}
