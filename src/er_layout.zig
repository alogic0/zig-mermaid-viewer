//! Crow's-foot endpoint geometry in the relationship's original direction.
const graph = @import("graph.zig");
const Cardinality = @import("flowchart_parser.zig").Cardinality;

pub const stem: f32 = 20;
const port_spacing: f32 = 16;

pub const Point = struct { x: f32, y: f32 };

/// Reserve a distinct attachment for every relationship sharing a box side.
pub fn portSpan(count: usize) f32 {
    return @as(f32, @floatFromInt(count + 1)) * port_spacing;
}

pub fn portOffset(g: graph.DirectedGraph, edge: graph.Edge, source: bool, horizontal: bool) f32 {
    const node = if (source) edge.source else edge.target;
    const neighbor = g.nodes.items[if (source) edge.target else edge.source];
    const position = if (horizontal) neighbor.y else neighbor.x;
    var count: usize = 0;
    var order: usize = 0;
    for (g.edges.items) |other| {
        if ((if (source) other.source else other.target) != node) continue;
        count += 1;
        const other_node = g.nodes.items[if (source) other.target else other.source];
        const other_pos = if (horizontal) other_node.y else other_node.x;
        if (other_pos < position or (other_pos == position and other.id < edge.id)) order += 1;
    }
    return (@as(f32, @floatFromInt(order)) - @as(f32, @floatFromInt(count - 1)) / 2) * port_spacing;
}

/// Draw the maximum at the entity and the minimum toward the central curve.
/// A gap in the stem keeps the optionality circle empty in every theme.
pub fn endpoint(sink: anytype, at: Point, outward: Point, value: Cardinality) !Point {
    const cross: Point = .{ .x = -outward.y * 5, .y = outward.x * 5 };
    const tip: Point = .{ .x = at.x + outward.x, .y = at.y + outward.y };
    const joint: Point = .{ .x = at.x + outward.x * 9, .y = at.y + outward.y * 9 };
    const minimum: Point = .{ .x = at.x + outward.x * 15, .y = at.y + outward.y * 15 };
    const end: Point = .{ .x = at.x + outward.x * stem, .y = at.y + outward.y * stem };
    const optional = value == .zero_or_one or value == .zero_or_more;
    const line_class = "zig-diagram-edge-line";
    if (optional) {
        try sink.line(at.x, at.y, minimum.x - outward.x * 3.5, minimum.y - outward.y * 3.5, line_class, null);
        try sink.circle(minimum.x, minimum.y, 3.5, "zig-diagram-node-box zig-diagram-er-zero");
        try sink.line(minimum.x + outward.x * 3.5, minimum.y + outward.y * 3.5, end.x, end.y, line_class, null);
    } else {
        try sink.line(at.x, at.y, end.x, end.y, line_class, null);
        try sink.line(minimum.x - cross.x, minimum.y - cross.y, minimum.x + cross.x, minimum.y + cross.y, line_class ++ " zig-diagram-er-one", null);
    }
    if (value == .one_or_more or value == .zero_or_more) {
        try sink.line(tip.x - cross.x, tip.y - cross.y, joint.x, joint.y, line_class ++ " zig-diagram-er-many", null);
        try sink.line(tip.x + cross.x, tip.y + cross.y, joint.x, joint.y, line_class ++ " zig-diagram-er-many", null);
    } else {
        const x = at.x + outward.x * 5;
        const y = at.y + outward.y * 5;
        try sink.line(x - cross.x, y - cross.y, x + cross.x, y + cross.y, line_class ++ " zig-diagram-er-one", null);
    }
    return end;
}
