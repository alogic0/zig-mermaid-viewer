//! Zig Mermaid Viewer & Diagram Typesetter
//!
//! A native, local-first diagram rendering engine in pure Zig.
const std = @import("std");

pub const version = "0.1.0";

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

test {
    _ = @import("font_metrics.zig");
    _ = @import("svg.zig");
    _ = @import("graph.zig");
    _ = @import("sequence_parser.zig");
    _ = @import("sequence_layout.zig");
}

test "root sanity check" {
    try std.testing.expectEqualStrings("0.1.0", version);
}
