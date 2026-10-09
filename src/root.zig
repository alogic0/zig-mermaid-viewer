//! Zig Mermaid Viewer & Diagram Typesetter
//!
//! A native, local-first diagram rendering engine in pure Zig.
const std = @import("std");

pub const version = "0.6.1";

pub const font_metrics = @import("font_metrics.zig");
pub const Font = font_metrics.Font;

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

pub const sugiyama_layering = @import("sugiyama_layering.zig");
pub const LayeredGraph = sugiyama_layering.LayeredGraph;

pub const sugiyama_crossing = @import("sugiyama_crossing.zig");
pub const minimizeCrossings = sugiyama_crossing.minimizeCrossings;

pub const sugiyama_layout = @import("sugiyama_layout.zig");
pub const FlowchartLayout = sugiyama_layout.FlowchartLayout;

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

    if (std.mem.startsWith(u8, trimmed, "sequenceDiagram")) {
        var diag = sequence_parser.parse(allocator, trimmed) catch |err| switch (err) {
            error.EmptyDiagram => return error.EmptyDiagram,
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidHeader, error.InvalidSyntax, error.UnknownParticipant => return error.InvalidSyntax,
        };
        defer diag.deinit(allocator);

        var layout = sequence_layout.SequenceLayout.solve(allocator, &diag, .{}) catch |err| switch (err) {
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
            error.GraphHasCycles => return error.InvalidSyntax,
        };
        defer layout.deinit(allocator);

        return layout.renderSvg(allocator) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.WriteFailed => return error.WriteFailed,
        };
    }

    return error.UnsupportedDiagramType;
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
    try std.testing.expectError(error.UnsupportedDiagramType, renderDiagramToSvg(std.testing.allocator, "classDiagram\n  class A"));
}
