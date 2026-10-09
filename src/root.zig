//! Zig Mermaid Viewer & Diagram Typesetter
//!
//! A native, local-first diagram rendering engine in pure Zig.
const std = @import("std");

pub const version = "0.5.0";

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

test {
    _ = @import("font_metrics.zig");
    _ = @import("svg.zig");
    _ = @import("graph.zig");
    _ = @import("sequence_parser.zig");
    _ = @import("sequence_layout.zig");
    _ = @import("flowchart_parser.zig");
    _ = @import("sugiyama_layering.zig");
    _ = @import("sugiyama_crossing.zig");
}

test "root sanity check" {
    try std.testing.expect(version.len > 0);
}
