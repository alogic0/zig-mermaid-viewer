//! Sugiyama layout solver and SVG renderer for flowcharts and graph diagrams.
//! Solves 2D layered coordinates and emits clean, responsive SVG.
const std = @import("std");
const parser = @import("flowchart_parser.zig");
const graph_mod = @import("graph.zig");
const layering_mod = @import("sugiyama_layering.zig");
const crossing_mod = @import("sugiyama_crossing.zig");
const font_mod = @import("font_metrics.zig");
const svg_mod = @import("svg.zig");
const class_layout = @import("class_layout.zig");
const er_layout = @import("er_layout.zig");

pub const LayoutOptions = struct {
    font_size: f32 = 14.0,
    node_padding_x: f32 = 24.0,
    node_height: f32 = 38.0,
    node_spacing: f32 = 40.0,
    /// Minimum gap; horizontal layers expand to contain their edge labels.
    layer_spacing: f32 = 56.0,
    margin_x: f32 = 36.0,
    margin_y: f32 = 36.0,
    crossing_iterations: usize = 6,
    max_label_width: f32 = 200.0,
    node_padding_y: f32 = 10.0,
    parallel_spacing: f32 = 40.0,
    self_loop_spacing: f32 = 48.0,
};

/// A complete set of centers in diagram pixels for a left-to-right flowchart.
/// A long edge has one bend per intermediate rank, counting from rank zero.
pub const FlowchartHints = struct {
    pub const Row = struct { id: []const u8, y: f32 };
    pub const Bend = struct { from: []const u8, to: []const u8, rank: u16, y: f32, dx: f32 = 0 };
    rows: []const Row,
    bends: []const Bend = &.{},
};

const group_padding = 18;
const group_header = 24;
const title_inset = 12;

// The measured face is regular, while hosts typically use semibold headings.
fn titleWidth(font: font_mod.Font, title: []const u8) f32 {
    return font.stringWidth(title) * 1.1 + 2 * title_inset;
}

/// Several groups can start or finish on the same rank. Reserve their
/// borders once, leaving the usual layer gap clear for connectors and text.
const GroupLayer = struct {
    before: f32 = 0,
    after: f32 = 0,
    span: f32 = 0,
    gap_center: f32 = 0,
    block_end: usize = 0,
    has_branch_labels: bool = false,
};

// Keep the middle branch straight when sibling rectangles have similar
// labels. Never stretch a row to accommodate an unusually wide sibling.
fn balanceRow(diagram: *const parser.FlowchartDiagram, nodes: []graph_mod.Node, row: []const graph_mod.NodeId, padding: f32) void {
    if (row.len < 2 or nodes[row[0]].is_dummy) return;
    const group = diagram.nodes.items[row[0]].subgraph_id orelse return;
    var widest: f32 = 0;
    var narrowest = std.math.floatMax(f32);
    for (row) |id| {
        if (nodes[id].is_dummy) return;
        const node = diagram.nodes.items[id];
        if (node.subgraph_id != group or node.shape != .rectangle) return;
        widest = @max(widest, nodes[id].width);
        narrowest = @min(narrowest, nodes[id].width);
    }
    if (widest - narrowest > 2 * padding) return;
    for (row) |id| nodes[id].width = widest;
}

// A group keeps the same cross-axis interval from its first rank to its
// last. Unowned nodes and bends use the spare space on their own rank.
const Band = struct {
    first: usize = std.math.maxInt(usize),
    last: usize = 0,
    start: f32 = 0,
    span: f32 = 0,
    row: f32 = 0,
    main: f32 = 0,
};

fn bandIndex(diagram: *const parser.FlowchartDiagram, node: graph_mod.Node) usize {
    if (!node.is_dummy) {
        if (diagram.nodes.items[node.id].subgraph_id) |id| return id;
    }
    return diagram.subgraphs.items.len + node.rank;
}

fn crossCoord(node: *graph_mod.Node, horizontal: bool) *f32 {
    return if (horizontal) &node.y else &node.x;
}

// A vertical fork can use each destination's column for its label when
// the destination has a single incoming edge. Merges and parallel links
// retain their own routing, as do bends belonging to long edges.
fn branchWidths(
    allocator: std.mem.Allocator,
    diagram: *const parser.FlowchartDiagram,
    graph: graph_mod.DirectedGraph,
    link_indices: []const usize,
    font: font_mod.Font,
) ![]f32 {
    var widths: []f32 = &.{};
    for (graph.edges.items) |edge| {
        if (edge.reversed or edge.orig_edge != null) continue;
        const text = diagram.links.items[link_indices[edge.id]].text;
        if (text.len == 0) continue;
        var fork = false;
        for (graph.edges.items) |other| {
            if (other.id == edge.id) continue;
            if (other.target == edge.target) {
                fork = false;
                break;
            }
            if (other.source == edge.source) fork = true;
        }
        if (!fork) continue;
        if (widths.len == 0) {
            widths = try allocator.alloc(f32, diagram.nodes.items.len);
            @memset(widths, 0);
        }
        // Leave breathing room even when the caller sets node spacing to zero.
        widths[edge.target] = font.stringWidth(text) * 1.1 + 16;
    }
    return widths;
}

fn placeGroups(
    allocator: std.mem.Allocator,
    diagram: *const parser.FlowchartDiagram,
    graph: graph_mod.DirectedGraph,
    ranks: []const std.ArrayList(graph_mod.NodeId),
    layers: []GroupLayer,
    branch_widths: []const f32,
    horizontal: bool,
    options: LayoutOptions,
    spacing: f32,
) !f32 {
    const groups = diagram.subgraphs.items;
    const bands = try allocator.alloc(Band, groups.len + ranks.len);
    defer allocator.free(bands);
    @memset(bands, .{});
    const nodes = graph.nodes.items;
    const font = font_mod.Font.init(options.font_size);

    // Measure each group's widest row. Store the local centers in crossing
    // order, even if members of two groups were interleaved by a sweep.
    for (ranks, 0..) |rank, i| {
        if (!horizontal) balanceRow(diagram, nodes, rank.items, options.node_padding_x);
        for (rank.items) |id| {
            const node = &nodes[id];
            const band = &bands[bandIndex(diagram, node.*)];
            if (band.first > i or band.last != i) {
                band.first = @min(band.first, i);
                band.last = i;
                band.row = 0;
                if (horizontal) band.main += node.width;
            } else band.row += options.node_spacing;
            var size = if (node.is_dummy) 20.0 else if (horizontal) node.height else node.width;
            if (id < branch_widths.len and branch_widths[id] > 0) {
                size = @max(size, branch_widths[id]);
                layers[i].has_branch_labels = true;
            }
            crossCoord(node, horizontal).* = band.row + size / 2;
            band.row += size;
            band.span = @max(band.span, band.row);
        }
        for (rank.items) |id| {
            const node = &nodes[id];
            crossCoord(node, horizontal).* -= bands[bandIndex(diagram, node.*)].row / 2;
        }
    }

    // Reserve a whole strip across the ranks a frame occupies. Disjoint
    // rank ranges can reuse the same space, including successive groups.
    const borders: f32 = if (horizontal) 2 * group_padding + group_header else 2 * group_padding;
    const gap = @max(options.node_spacing, borders + 12);
    for (bands, 0..) |*band, index| {
        if (band.first > band.last) continue;
        const range = layers[band.first .. band.last + 1];
        if (index < groups.len) {
            const inner = titleWidth(font, groups[index].title) - 2 * group_padding;
            var pad: f32 = group_padding;
            if (horizontal) {
                // Even the narrowest span includes all the intervening gaps.
                const width = band.main + @as(f32, @floatFromInt(band.last - band.first)) * spacing;
                pad += @max(0, inner - width) / 2;
            } else band.span = @max(band.span, inner);
            const before: f32 = if (diagram.direction == .top_to_bottom) group_header else 0;
            const after: f32 = if (diagram.direction == .bottom_to_top) group_header else 0;
            range[0].before = @max(range[0].before, pad + before);
            range[range.len - 1].after = @max(range[range.len - 1].after, pad + after);
        }
        for (range) |layer| band.start = @max(band.start, layer.span);
        if (band.start > 0) band.start += gap;
        for (range) |*layer| {
            layer.span = band.start + band.span;
            layer.block_end = @max(layer.block_end, band.last);
        }
    }

    // Center overlapping groups as one block. Center standalone rows
    // independently so a merge below the groups returns to the midline.
    var widest: f32 = 0;
    var first: usize = 0;
    while (first < ranks.len) {
        var last = first;
        var span: f32 = 0;
        var i = first;
        while (i <= last) : (i += 1) {
            last = @max(last, layers[i].block_end);
            span = @max(span, layers[i].span);
        }
        widest = @max(widest, span);
        for (first..last + 1) |r| {
            const free = &bands[groups.len + r];
            free.span = span - free.start;
            layers[r].span = 0;
            for (ranks[r].items) |id| {
                const node = &nodes[id];
                const band = bands[bandIndex(diagram, node.*)];
                const pos = crossCoord(node, horizontal);
                pos.* += band.start + (band.span - span) / 2;
                const size = if (horizontal) node.height else node.width;
                layers[r].span = @max(layers[r].span, 2 * @abs(pos.*) + size);
            }
        }
        first = last + 1;
    }
    return widest;
}

pub const FlowchartLayout = struct {
    diagram: *const parser.FlowchartDiagram,
    options: LayoutOptions,
    font: font_mod.Font,
    graph: graph_mod.DirectedGraph,
    link_indices: []usize,
    layered: layering_mod.LayeredGraph,
    group_layers: []GroupLayer = &.{},
    branch_widths: []f32 = &.{},
    total_width: f32,
    total_height: f32,

    pub fn solve(
        allocator: std.mem.Allocator,
        diagram: *const parser.FlowchartDiagram,
        options: LayoutOptions,
    ) !FlowchartLayout {
        inline for (.{ "font_size", "node_height", "max_label_width", "parallel_spacing", "self_loop_spacing" }) |field| {
            const value = @field(options, field);
            if (!std.math.isFinite(value) or value <= 0) return error.InvalidOptions;
        }
        inline for (.{ "node_padding_x", "node_padding_y", "node_spacing", "layer_spacing", "margin_x", "margin_y" }) |field| {
            const value = @field(options, field);
            if (!std.math.isFinite(value) or value < 0) return error.InvalidOptions;
        }
        if (diagram.nodes.items.len > std.math.maxInt(u16)) return error.LimitExceeded;
        if (diagram.class_boxes.items.len != 0 and diagram.class_boxes.items.len != diagram.nodes.items.len) return error.InvalidDiagram;
        const is_horizontal = (diagram.direction == .left_to_right or diagram.direction == .right_to_left);
        const font = font_mod.Font.init(options.font_size);

        var g = graph_mod.DirectedGraph.init();
        errdefer g.deinit(allocator);

        // 1. Add all nodes to DirectedGraph with measured bounds
        for (diagram.nodes.items, 0..) |n, index| {
            if (n.subgraph_id) |id| {
                if (id >= diagram.subgraphs.items.len or diagram.subgraphs.items[id].id != id) return error.InvalidDiagram;
            }
            const n_id = try g.addNode(allocator, n.id_name);
            if (diagram.class_boxes.items.len != 0) {
                const box = diagram.class_boxes.items[index];
                var size = class_layout.measure(font, n.id_name, box, options.node_padding_x, options.node_padding_y);
                if (box.kind == .entity) {
                    var degree: usize = 0;
                    var loops: usize = 0;
                    for (diagram.links.items) |link| {
                        if (link.from == index and link.to == index) {
                            loops += 1;
                            if (is_horizontal) size.width = @max(size.width, font.stringWidth(link.text) + 16);
                        } else if (link.from == index or link.to == index) degree += 1;
                    }
                    if (is_horizontal) {
                        size.height = @max(size.height, er_layout.portSpan(degree));
                        size.width = @max(size.width, er_layout.portSpan(2 * loops));
                    } else {
                        size.width = @max(size.width, er_layout.portSpan(degree));
                        size.height = @max(size.height, er_layout.portSpan(2 * loops));
                    }
                }
                g.nodes.items[n_id].width = size.width;
                g.nodes.items[n_id].height = size.height;
                continue;
            }
            if (n.shape == .state_start or n.shape == .state_end) {
                const diameter: f32 = if (n.shape == .state_start) 16 else 24;
                g.nodes.items[n_id].width = diameter;
                g.nodes.items[n_id].height = diameter;
                continue;
            }
            const text = try font.wrapText(allocator, n.label, options.max_label_width);
            defer allocator.free(text.lines);
            var node_w = @max(70.0, text.width + options.node_padding_x * 2.0);
            var node_h = @max(options.node_height, text.height + options.node_padding_y * 2.0);

            switch (n.shape) {
                .rhombus => {
                    node_w *= 2.0;
                    node_h *= 2.0;
                },
                .circle => {
                    const dia = @sqrt(node_w * node_w + node_h * node_h);
                    node_w = dia;
                    node_h = dia;
                },
                .hexagon => {
                    node_w += 24.0;
                },
                else => {},
            }

            g.nodes.items[n_id].width = node_w;
            g.nodes.items[n_id].height = node_h;
        }

        // Self-links are drawn outside their node and do not constrain ranks.
        const link_indices = try allocator.alloc(usize, diagram.links.items.len);
        errdefer allocator.free(link_indices);
        var route_padding: f32 = 0;
        for (diagram.links.items, 0..) |lnk, link_index| {
            if (lnk.from >= diagram.nodes.items.len or lnk.to >= diagram.nodes.items.len) return error.InvalidDiagram;
            if (lnk.from == lnk.to) {
                var count: usize = 0;
                for (diagram.links.items) |other| if (other.from == lnk.from and other.to == lnk.to) {
                    count += 1;
                };
                route_padding = @max(route_padding, @as(f32, @floatFromInt(count)) * options.self_loop_spacing + (if (lnk.cardinality != null) font.stringWidth(lnk.text) + 8 else font.stringWidth(lnk.text) / 2.0));
                continue;
            }
            const id = try g.addEdge(allocator, lnk.from, lnk.to, "");
            link_indices[id] = link_index;
        }

        // 3. Remove cycles to ensure DAG
        try g.breakCycles(allocator);

        // 4. Assign ranks & proper layering with dummy nodes
        var layered = try layering_mod.assignRanksAndLayers(allocator, &g);
        errdefer layered.deinit(allocator);

        // 5. Minimize crossings via Barycenter heuristic
        try crossing_mod.minimizeCrossings(allocator, &layered, options.crossing_iterations);

        // 6. Coordinate Assignment
        const grouped = diagram.subgraphs.items.len != 0;
        const branch_widths: []f32 = if (!is_horizontal and diagram.class_boxes.items.len == 0)
            try branchWidths(allocator, diagram, g, link_indices, font)
        else
            &.{};
        errdefer allocator.free(branch_widths);
        const centered = grouped or branch_widths.len != 0;
        const group_layers = try allocator.alloc(GroupLayer, if (centered) layered.num_layers else 0);
        errdefer allocator.free(group_layers);
        @memset(group_layers, .{});
        var layer_spacing = options.layer_spacing;
        for (diagram.links.items) |link| {
            if (link.from == link.to) continue;
            const clearance: f32 = if (link.cardinality != null) 2 * er_layout.stem else 0;
            if (is_horizontal and link.text.len != 0) {
                layer_spacing = @max(layer_spacing, font.stringWidth(link.text) + clearance + 16);
            } else if (centered and link.text.len != 0) {
                layer_spacing = @max(layer_spacing, font.lineHeight() + 32);
            } else if (link.cardinality != null) layer_spacing = @max(layer_spacing, clearance + 30);
        }

        // Step 6a: Assign layer-dependent coordinates (Y for TD, X for LR)
        const max_cross_dim = if (centered)
            try placeGroups(allocator, diagram, g, layered.layers, group_layers, branch_widths, is_horizontal, options, layer_spacing)
        else
            0;
        var cur_main: f32 = if (is_horizontal) options.margin_x else options.margin_y;

        for (layered.layers, 0..) |rank, l_idx| {
            var layer_max_main: f32 = 0;
            for (rank.items) |n_id| {
                const n = g.nodes.items[n_id];
                layer_max_main = @max(layer_max_main, if (is_horizontal) n.width else n.height);
            }
            if (layer_max_main == 0) layer_max_main = 20.0;
            if (centered) {
                const layer = &group_layers[l_idx];
                // Allow the bend to reach the label column before the text
                // and leave a straight stem between the text and arrowhead.
                if (layer.has_branch_labels) cur_main += 24;
                layer.gap_center = cur_main - layer_spacing / 2;
                if (layer.has_branch_labels) cur_main += 8;
                cur_main += layer.before;
            }

            const center_main = cur_main + layer_max_main / 2.0;

            for (rank.items) |n_id| {
                if (is_horizontal) {
                    g.nodes.items[n_id].x = center_main;
                } else {
                    g.nodes.items[n_id].y = center_main;
                }
            }

            cur_main += layer_max_main + layer_spacing;
            if (centered) cur_main += group_layers[l_idx].after;
        }

        const total_main = cur_main - layer_spacing + (if (is_horizontal) options.margin_x else options.margin_y);

        // Shorter centered layers already have room at both sides. Only add
        // padding for the part of a label that could extend beyond that space.
        for (g.edges.items) |e| {
            if (e.orig_edge != null and e.orig_edge != e.id) continue;
            if (e.target < branch_widths.len and branch_widths[e.target] > 0) continue;
            const lane = parallelLane(diagram, link_indices[e.id], font, options.parallel_spacing);
            var padding = @abs(lane.offset) + lane.label_width / 2;
            if (centered and e.orig_edge == null) {
                const a = group_layers[g.nodes.items[e.source].rank].span;
                const b = group_layers[g.nodes.items[e.target].rank].span;
                padding -= (max_cross_dim - @max(a, b)) / 2;
            }
            route_padding = @max(route_padding, padding);
        }

        // Step 6b: Assign cross-axis coordinates (X for TD, Y for LR)
        const cross_margin = route_padding + (if (is_horizontal) options.margin_y else options.margin_x);
        const side: f32 = if (grouped) group_padding else 0;
        const header: f32 = if (grouped and is_horizontal) group_header else 0;
        const cross_start = cross_margin + side + header;
        var max_cross = cross_start + max_cross_dim;
        if (centered) {
            for (g.nodes.items) |*node| crossCoord(node, is_horizontal).* += cross_start + max_cross_dim / 2;
        } else {
            for (layered.layers) |rank| {
                var cur_cross = cross_start;
                for (rank.items) |n_id| {
                    const node = &g.nodes.items[n_id];
                    const size = if (node.is_dummy) 20.0 else if (is_horizontal) node.height else node.width;
                    const center = cur_cross + size / 2;
                    crossCoord(node, is_horizontal).* = center;
                    cur_cross += size;
                    max_cross = @max(max_cross, if (node.is_dummy) center else cur_cross);
                    cur_cross += options.node_spacing;
                }
            }
        }

        const total_cross = max_cross + cross_margin + side;

        const total_w = if (is_horizontal) total_main else total_cross;
        const total_h = if (is_horizontal) total_cross else total_main;

        // Invert for BT or RL if requested
        if (diagram.direction == .bottom_to_top) {
            for (g.nodes.items) |*n| {
                n.y = total_h - n.y;
            }
        } else if (diagram.direction == .right_to_left) {
            for (g.nodes.items) |*n| {
                n.x = total_w - n.x;
            }
        }
        if (diagram.direction == .bottom_to_top or diagram.direction == .right_to_left) {
            for (group_layers) |*layer| layer.gap_center = total_main - layer.gap_center;
        }

        return .{
            .diagram = diagram,
            .options = options,
            .font = font,
            .graph = g,
            .link_indices = link_indices,
            .layered = layered,
            .group_layers = group_layers,
            .branch_widths = branch_widths,
            .total_width = @max(160.0, total_w),
            .total_height = @max(120.0, total_h),
        };
    }

    pub fn deinit(self: *FlowchartLayout, allocator: std.mem.Allocator) void {
        allocator.free(self.group_layers);
        allocator.free(self.branch_widths);
        self.layered.deinit(allocator);
        self.graph.deinit(allocator);
        allocator.free(self.link_indices);
    }

    fn flowPort(self: *const FlowchartLayout, edge: graph_mod.Edge, source: bool, horizontal: bool) f32 {
        const node = self.graph.nodes.items[if (source) edge.source else edge.target];
        if (node.is_dummy or self.diagram.nodes.items[node.id].shape != .rectangle) return 0;
        const order = self.graph.portOrder(edge, source, horizontal);
        const face = if (horizontal) node.height else node.width;
        return order.offset(face / @as(f32, @floatFromInt(order.count + 1)));
    }

    /// Apply all positions together or return false with the layout unchanged.
    /// No caller-provided strings or scratch allocations are retained.
    pub fn applyHints(self: *FlowchartLayout, allocator: std.mem.Allocator, hints: FlowchartHints) !bool {
        const nodes = self.graph.nodes.items;
        const real = self.diagram.nodes.items;
        const links = self.diagram.links.items;
        if (self.diagram.direction != .left_to_right or self.diagram.subgraphs.items.len != 0 or
            self.diagram.class_boxes.items.len != 0 or real.len == 0 or real.len > nodes.len or
            hints.rows.len != real.len or hints.bends.len != nodes.len - real.len) return false;
        for (links, 0..) |link, i| {
            if (link.from == link.to or self.graph.edges.items[i].reversed) return false;
            // Parallel lanes have extra offsets and cannot share one bend key.
            for (links[0..i]) |prior| {
                if (prior.from == link.from and prior.to == link.to) return false;
            }
        }

        const Position = struct { x: f32, y: f32 };
        const positions = try allocator.alloc(?Position, nodes.len);
        defer allocator.free(positions);
        @memset(positions, null);
        for (hints.rows) |row| {
            const id = self.diagram.findNodeByName(row.id) orelse return false;
            if (positions[id] != null) return false;
            positions[id] = .{ .x = nodes[id].x, .y = row.y };
        }
        for (hints.bends) |bend| {
            const from = self.diagram.findNodeByName(bend.from) orelse return false;
            const to = self.diagram.findNodeByName(bend.to) orelse return false;
            if (bend.rank >= self.layered.layers.len or !std.math.isFinite(bend.dx)) return false;
            const layer = self.layered.layers[bend.rank].items;
            const id = for (layer) |id| {
                const original = nodes[id].orig_edge orelse continue;
                const link = links[self.link_indices[original]];
                if (link.from == from and link.to == to) break id;
            } else return false;
            if (positions[id] != null) return false;
            // Stay inside the column so bends cannot consume the adjacent label gaps.
            // Use the solved column center, even when applying a second set of hints.
            var widest = nodes[id];
            for (layer) |peer| {
                if (nodes[peer].width > widest.width) widest = nodes[peer];
            }
            if (widest.is_dummy or @abs(bend.dx) > widest.width / 2) return false;
            positions[id] = .{ .x = widest.x + bend.dx, .y = bend.y };
        }
        var bottom: f32 = 0;
        for (self.layered.layers) |layer| {
            for (layer.items, 0..) |id, i| {
                const y = (positions[id] orelse return false).y;
                const half = nodes[id].height / 2;
                if (!std.math.isFinite(y) or y < @max(half, self.options.font_size + 4) or
                    y > 1_000_000) return false;
                for (layer.items[0..i]) |peer| {
                    if (@abs(y - positions[peer].?.y) < half + nodes[peer].height / 2 + 4) return false;
                }
                bottom = @max(bottom, y + half);
            }
        }
        const height = @max(120, bottom + self.options.margin_y);
        if (!std.math.isFinite(height)) return false;
        for (nodes, positions) |*node, pos| {
            node.x = pos.?.x;
            node.y = pos.?.y;
        }
        self.total_height = height;
        return true;
    }

    pub fn renderSvg(self: *const FlowchartLayout, allocator: std.mem.Allocator) ![]u8 {
        var svg = svg_mod.SvgWriter.init(allocator);
        errdefer svg.deinit();
        try self.draw(.{ .allocator = allocator, .sink = &svg });
        return svg.toOwnedSlice();
    }

    /// Emit the same geometry to an SVG writer or another typed drawing sink.
    /// The sink must copy borrowed strings/points before each call returns.
    pub fn draw(self: *const FlowchartLayout, input: anytype) !void {
        const allocator: std.mem.Allocator = input.allocator;
        const svg = input.sink;

        try svg.startSvg(self.total_width, self.total_height);
        try svg.writeStandardDefs();

        const is_horizontal = (self.diagram.direction == .left_to_right or self.diagram.direction == .right_to_left);

        // 1. Render Subgraph boundaries (if any)
        if (self.diagram.subgraphs.items.len > 0) {
            try svg.startGroup("zig-diagram-subgraphs");
            for (self.diagram.subgraphs.items) |sg| {
                try svg.entity(.{ .kind = .flow_subgraph, .name = sg.name });
                var min_x: f32 = std.math.floatMax(f32);
                var min_y: f32 = std.math.floatMax(f32);
                var max_x: f32 = -std.math.floatMax(f32);
                var max_y: f32 = -std.math.floatMax(f32);
                var has_nodes = false;

                for (self.diagram.nodes.items, 0..) |pn, idx| {
                    if (pn.subgraph_id == sg.id and idx < self.graph.nodes.items.len) {
                        const gn = self.graph.nodes.items[idx];
                        const width = if (idx < self.branch_widths.len) @max(gn.width, self.branch_widths[idx]) else gn.width;
                        has_nodes = true;
                        min_x = @min(min_x, gn.x - width / 2.0);
                        min_y = @min(min_y, gn.y - gn.height / 2.0);
                        max_x = @max(max_x, gn.x + width / 2.0);
                        max_y = @max(max_y, gn.y + gn.height / 2.0);
                    }
                }

                if (has_nodes) {
                    const box_w = @max(max_x - min_x + 2 * group_padding, titleWidth(self.font, sg.title));
                    const box_x = (min_x + max_x - box_w) / 2;
                    const box_y = min_y - group_padding - group_header;
                    const box_h = (max_y - min_y) + group_padding * 2 + group_header;

                    try svg.rect(box_x, box_y, box_w, box_h, 6.0, 6.0, "zig-diagram-subgraph-box");
                    try svg.textSingleLine(box_x + title_inset, box_y + 22.0, .start, "zig-diagram-subgraph-label", sg.title);
                }
            }
            try svg.endGroup();
        }

        // 2. Render Edges with smooth Bézier splines
        try svg.startGroup("zig-diagram-edges");
        for (self.graph.edges.items) |e| {
            const original_index = e.orig_edge orelse e.id;
            const link_index = self.link_indices[original_index];
            var segment_key: [48]u8 = undefined;
            const segment_name: []const u8 = if (e.id == original_index) "" else try std.fmt.bufPrint(&segment_key, "segment-{d}", .{e.id});
            try svg.entity(.{ .kind = .flow_edge, .index = @as(u32, @intCast(link_index)), .name = segment_name });
            const u = self.graph.nodes.items[e.source];
            const v = self.graph.nodes.items[e.target];
            const reversed = self.graph.edges.items[original_index].reversed;
            const forward = self.diagram.direction == .top_to_bottom or self.diagram.direction == .left_to_right;
            const sign: f32 = if (forward) 1 else -1;

            var x1: f32 = undefined;
            var y1: f32 = undefined;
            var x2: f32 = undefined;
            var y2: f32 = undefined;

            if (is_horizontal) {
                x1 = if (u.is_dummy) u.x else u.x + sign * u.width / 2.0;
                y1 = u.y;
                x2 = if (v.is_dummy) v.x else v.x - sign * v.width / 2.0;
                y2 = v.y;
            } else {
                x1 = u.x;
                y1 = if (u.is_dummy) u.y else u.y + sign * u.height / 2.0;
                x2 = v.x;
                y2 = if (v.is_dummy) v.y else v.y - sign * v.height / 2.0;
            }

            // Arrow marker only on final segment entering a real node
            var arrow_marker: ?[]const u8 = null;
            var line_class: []const u8 = "zig-diagram-edge-line";

            // Original link indices survive cycle breaking and dummy insertion.
            const link = self.diagram.links.items[link_index];
            line_class = switch (link.stroke) {
                .dotted => "zig-diagram-edge-line zig-diagram-edge-dotted",
                .thick => "zig-diagram-edge-line zig-diagram-edge-thick",
                .solid => "zig-diagram-edge-line",
            };
            const final_segment = if (reversed) !u.is_dummy else !v.is_dummy;
            if (final_segment) {
                arrow_marker = switch (link.head) {
                    .arrow => "arrow",
                    .circle => "circle",
                    .cross => "cross",
                    .none, .inheritance => null,
                };
            }
            if (link.cardinality) |cards| {
                const outward: er_layout.Point = if (is_horizontal) .{ .x = sign, .y = 0 } else .{ .x = 0, .y = sign };
                if (!u.is_dummy) {
                    const shift = er_layout.portOffset(self.graph, e, true, is_horizontal);
                    const at: er_layout.Point = .{ .x = x1 + (if (is_horizontal) 0 else shift), .y = y1 + (if (is_horizontal) shift else 0) };
                    const end = try er_layout.endpoint(svg, at, outward, if (reversed) cards.to else cards.from);
                    x1 = end.x;
                    y1 = end.y;
                }
                if (!v.is_dummy) {
                    const shift = er_layout.portOffset(self.graph, e, false, is_horizontal);
                    const at: er_layout.Point = .{ .x = x2 + (if (is_horizontal) 0 else shift), .y = y2 + (if (is_horizontal) shift else 0) };
                    const end = try er_layout.endpoint(svg, at, .{ .x = -outward.x, .y = -outward.y }, if (reversed) cards.from else cards.to);
                    x2 = end.x;
                    y2 = end.y;
                }
            } else if (self.group_layers.len != 0) {
                if (is_horizontal) {
                    y1 += self.flowPort(e, true, true);
                    y2 += self.flowPort(e, false, true);
                } else {
                    x1 += self.flowPort(e, true, false);
                    x2 += self.flowPort(e, false, false);
                }
            }
            if (reversed) {
                std.mem.swap(f32, &x1, &x2);
                std.mem.swap(f32, &y1, &y2);
            }

            const lane = parallelLane(self.diagram, link_index, self.font, self.options.parallel_spacing);
            const label = link.text.len > 0 and final_segment;
            const gap = if (self.group_layers.len != 0) self.group_layers[v.rank].gap_center else null;
            const branch = v.id < self.branch_widths.len and self.branch_widths[v.id] > 0;
            // Parallel logical links receive separate curves and label lanes.
            var path_d: []u8 = undefined;
            if (is_horizontal) {
                const mid_x = (x1 + x2) / 2.0;
                path_d = try std.fmt.allocPrint(
                    allocator,
                    "M {d:.1} {d:.1} C {d:.1} {d:.1}, {d:.1} {d:.1}, {d:.1} {d:.1}",
                    .{ x1, y1, mid_x, y1 + lane.offset, mid_x, y2 + lane.offset, x2, y2 },
                );
            } else if (label and gap != null and lane.offset == 0 and (branch or @abs(x1 - x2) < 0.05)) {
                // Interrupt the vertical stroke behind the label. Both pieces
                // belong to one path, so only the destination gets an arrow.
                const half_gap = (self.font.lineHeight() / 2 + 5) * (if (y2 > y1) @as(f32, 1) else -1);
                const stop = gap.? - half_gap;
                const bend = (y1 + stop) / 2;
                path_d = try std.fmt.allocPrint(
                    allocator,
                    "M {d:.1} {d:.1} C {d:.1} {d:.1}, {d:.1} {d:.1}, {d:.1} {d:.1} M {d:.1} {d:.1} V {d:.1}",
                    .{ x1, y1, x1, bend, x2, bend, x2, stop, x2, gap.? + half_gap, y2 },
                );
            } else {
                const mid_y = (y1 + y2) / 2.0;
                path_d = try std.fmt.allocPrint(
                    allocator,
                    "M {d:.1} {d:.1} C {d:.1} {d:.1}, {d:.1} {d:.1}, {d:.1} {d:.1}",
                    .{ x1, y1, x1 + lane.offset, mid_y, x2 + lane.offset, mid_y, x2, y2 },
                );
            }
            defer allocator.free(path_d);

            try svg.path(path_d, line_class, arrow_marker);
            if (final_segment and link.head == .inheritance) {
                const dx = if (is_horizontal) (x2 - x1) / 2 else -lane.offset;
                const dy = if (is_horizontal) -lane.offset else (y2 - y1) / 2;
                try class_layout.drawInheritance(svg, x2, y2, dx, dy);
            }

            // Edge label
            if (label) {
                var lbl_x = (x1 + x2) / 2.0 + (if (is_horizontal) @as(f32, 0) else lane.offset * 0.75);
                var lbl_y = (y1 + y2) / 2.0 - 4.0 + (if (is_horizontal) lane.offset * 0.75 else @as(f32, 0));
                if (gap) |center| {
                    if (is_horizontal) lbl_x = center else lbl_y = center + self.font.baselineOffset() - self.font.lineHeight() / 2;
                }
                try svg.textSingleLine(if (branch) x2 else lbl_x, lbl_y, .middle, "zig-diagram-edge-label", link.text);
            }
        }
        for (self.diagram.links.items, 0..) |link, link_index| {
            if (link.from != link.to) continue;
            try svg.entity(.{ .kind = .flow_edge, .index = @as(u32, @intCast(link_index)) });
            const node = self.graph.nodes.items[link.from];
            var ordinal: usize = 0;
            for (self.diagram.links.items[0..link_index]) |earlier| if (earlier.from == link.from and earlier.to == link.to) {
                ordinal += 1;
            };
            const extent = @as(f32, @floatFromInt(ordinal + 1)) * self.options.self_loop_spacing;
            var bytes: [512]u8 = undefined;
            const outward: er_layout.Point = if (is_horizontal) .{ .x = 0, .y = 1 } else .{ .x = 1, .y = 0 };
            var a: er_layout.Point = if (is_horizontal) .{ .x = node.x - node.width / 4, .y = node.y + node.height / 2 } else .{ .x = node.x + node.width / 2, .y = node.y - node.height / 4 };
            var b: er_layout.Point = if (is_horizontal) .{ .x = node.x + node.width / 4, .y = a.y } else .{ .x = a.x, .y = node.y + node.height / 4 };
            if (link.cardinality) |cards| {
                const spread = er_layout.portSpan(ordinal) - 8;
                if (is_horizontal) {
                    a.x = node.x - spread;
                    b.x = node.x + spread;
                } else {
                    a.y = node.y - spread;
                    b.y = node.y + spread;
                }
                a = try er_layout.endpoint(svg, a, outward, cards.from);
                b = try er_layout.endpoint(svg, b, outward, cards.to);
            }
            const reach = extent - (if (link.cardinality != null) er_layout.stem else 0);
            const d = try std.fmt.bufPrint(&bytes, "M {d:.1} {d:.1} C {d:.1} {d:.1}, {d:.1} {d:.1}, {d:.1} {d:.1}", .{ a.x, a.y, a.x + outward.x * reach, a.y + outward.y * reach, b.x + outward.x * reach, b.y + outward.y * reach, b.x, b.y });
            const marker: ?[]const u8 = switch (link.head) {
                .arrow => "arrow",
                .circle => "circle",
                .cross => "cross",
                .none, .inheritance => null,
            };
            const class = switch (link.stroke) {
                .solid => "zig-diagram-edge-line",
                .dotted => "zig-diagram-edge-line zig-diagram-edge-dotted",
                .thick => "zig-diagram-edge-line zig-diagram-edge-thick",
            };
            try svg.path(d, class, marker);
            if (link.text.len > 0) {
                const align_start = link.cardinality != null and !is_horizontal;
                const x = node.x + (if (is_horizontal) @as(f32, 0) else node.width / 2 + extent * 0.75);
                const y = node.y + (if (is_horizontal) node.height / 2 + extent * 0.75 else @as(f32, -4));
                try svg.textSingleLine(x + (if (align_start) @as(f32, 6) else 0), y, if (align_start) .start else .middle, "zig-diagram-edge-label", link.text);
            }
        }
        try svg.endGroup();

        // 3. Render Nodes with shapes and labels
        try svg.startGroup("zig-diagram-nodes");
        for (self.diagram.nodes.items, 0..) |pn, idx| {
            if (idx >= self.graph.nodes.items.len) break;
            try svg.entity(.{ .kind = .flow_node, .name = pn.id_name });
            const gn = self.graph.nodes.items[idx];
            if (gn.is_dummy) continue;
            if (self.diagram.class_boxes.items.len != 0) {
                try class_layout.draw(svg, gn, pn.id_name, self.diagram.class_boxes.items[idx], self.font, self.options.node_padding_x, self.options.node_padding_y);
                continue;
            }

            const w = gn.width;
            const h = gn.height;
            const x = gn.x;
            const y = gn.y;
            const left = x - w / 2.0;
            const top = y - h / 2.0;

            switch (pn.shape) {
                .state_start => {
                    try svg.circle(x, y, w / 2, "zig-diagram-arrow zig-diagram-state-start");
                    continue;
                },
                .state_end => {
                    const class = "zig-diagram-node-box zig-diagram-state-end";
                    // Existing custom sinks can apply the outline from the class.
                    if (@hasDecl(@TypeOf(svg.*), "circleOutline"))
                        try svg.circleOutline(x, y, w / 2, class)
                    else
                        try svg.circle(x, y, w / 2, class);
                    try svg.circle(x, y, w / 4, "zig-diagram-arrow zig-diagram-state-end-dot");
                    continue;
                },
                .rectangle => {
                    try svg.rect(left, top, w, h, 2.0, 2.0, "zig-diagram-node-box");
                },
                .rounded_rectangle => {
                    try svg.rect(left, top, w, h, 8.0, 8.0, "zig-diagram-node-box");
                },
                .stadium => {
                    try svg.rect(left, top, w, h, h / 2.0, h / 2.0, "zig-diagram-node-box");
                },
                .circle => {
                    try svg.circle(x, y, @max(w, h) / 2.0, "zig-diagram-node-box");
                },
                .rhombus => {
                    const pts = [_][2]f32{
                        .{ x, top },
                        .{ left + w, y },
                        .{ x, top + h },
                        .{ left, y },
                    };
                    try svg.polygon(&pts, "zig-diagram-node-box");
                },
                .hexagon => {
                    const inset: f32 = 12.0;
                    const pts = [_][2]f32{
                        .{ left + inset, top },
                        .{ left + w - inset, top },
                        .{ left + w, y },
                        .{ left + w - inset, top + h },
                        .{ left + inset, top + h },
                        .{ left, y },
                    };
                    try svg.polygon(&pts, "zig-diagram-node-box");
                },
                .parallelogram => {
                    const skew: f32 = 12.0;
                    const pts = [_][2]f32{
                        .{ left + skew, top },
                        .{ left + w, top },
                        .{ left + w - skew, top + h },
                        .{ left, top + h },
                    };
                    try svg.polygon(&pts, "zig-diagram-node-box");
                },
                .trapezoid => {
                    const inset: f32 = 12.0;
                    const pts = [_][2]f32{
                        .{ left + inset, top },
                        .{ left + w - inset, top },
                        .{ left + w, top + h },
                        .{ left, top + h },
                    };
                    try svg.polygon(&pts, "zig-diagram-node-box");
                },
                .cylinder => {
                    // Cylinder shape: top rect with rounded ends
                    try svg.rect(left, top, w, h, 6.0, 6.0, "zig-diagram-node-box");
                },
                .asymmetric => {
                    const arrow_w: f32 = 10.0;
                    const pts = [_][2]f32{
                        .{ left, top },
                        .{ left + w - arrow_w, top },
                        .{ left + w, y },
                        .{ left + w - arrow_w, top + h },
                        .{ left, top + h },
                    };
                    try svg.polygon(&pts, "zig-diagram-node-box");
                },
            }

            const text = try self.font.wrapText(allocator, pn.label, self.options.max_label_width);
            defer allocator.free(text.lines);
            for (text.lines, 0..) |line, line_index| {
                const baseline = if (text.lines.len == 1) y + 5 else y - text.height / 2 + self.font.baselineOffset() + @as(f32, @floatFromInt(line_index)) * self.font.lineHeight();
                try svg.textSingleLine(x, baseline, .middle, "zig-diagram-label", line.text);
            }
        }
        try svg.endGroup();

        try svg.endSvg();
    }
};

const Lane = struct { offset: f32, label_width: f32 };
fn parallelLane(diagram: *const parser.FlowchartDiagram, index: usize, font: font_mod.Font, spacing: f32) Lane {
    const link = diagram.links.items[index];
    var count: usize = 0;
    var ordinal: usize = 0;
    var label_width: f32 = 0;
    for (diagram.links.items, 0..) |other, other_index| {
        if ((other.from == link.from and other.to == link.to) or (other.from == link.to and other.to == link.from)) {
            count += 1;
            if (other_index < index) ordinal += 1;
            label_width = @max(label_width, font.stringWidth(other.text));
        }
    }
    if (count < 2) return .{ .offset = 0, .label_width = label_width };
    const distance = @max(spacing, (label_width + 16) / 0.75);
    return .{ .offset = (@as(f32, @floatFromInt(ordinal)) - @as(f32, @floatFromInt(count - 1)) / 2) * distance, .label_width = label_width };
}

test "horizontal cycle and parallel edge labels fit between facing node boxes" {
    const a = std.testing.allocator;
    for ([_][]const u8{ "LR", "RL" }) |direction| {
        const source = try std.fmt.allocPrint(
            a,
            "flowchart {s}\n A[Read] --> B[Review]\n A -->|A detailed second review| B\n B -->|revise| A",
            .{direction},
        );
        defer a.free(source);
        var diagram = try parser.parse(a, source);
        defer diagram.deinit(a);
        var layout = try FlowchartLayout.solve(a, &diagram, .{ .layer_spacing = 4 });
        defer layout.deinit(a);
        const first = layout.graph.nodes.items[0];
        const second = layout.graph.nodes.items[1];
        const gap = @abs(first.x - second.x) - (first.width + second.width) / 2;
        try std.testing.expect(gap >= layout.font.stringWidth("A detailed second review") + 15.9);
    }
}

test "flowchart layout solves coordinates and produces valid SVG" {
    const src =
        \\graph TD
        \\  Start[Start Processing] --> Ready{Is Ready?}
        \\  Ready -->|Yes| Go([Proceed Now])
        \\  Ready -. No .-> Stop((Halt))
        \\  Go ==> Done{{Completed}}
        \\  Stop --- Done
    ;

    var diag = try parser.parse(std.testing.allocator, src);
    defer diag.deinit(std.testing.allocator);

    var layout = try FlowchartLayout.solve(std.testing.allocator, &diag, .{});
    defer layout.deinit(std.testing.allocator);

    try std.testing.expect(layout.total_width > 100.0);
    try std.testing.expect(layout.total_height > 100.0);

    const svg_out = try layout.renderSvg(std.testing.allocator);
    defer std.testing.allocator.free(svg_out);

    try std.testing.expect(std.mem.indexOf(u8, svg_out, "<svg") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Start Processing") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Is Ready?") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Proceed Now") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "zig-diagram-node-box") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "zig-diagram-edge-line") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "</svg>") != null);
}

test "flowchart layout handles LR horizontal orientation with subgraphs" {
    const src =
        \\flowchart LR
        \\  subgraph Pipeline [Build Pipeline]
        \\    Build[Compile] --> Test[Run Tests]
        \\  end
        \\  Deploy([Deploy Prod])
        \\  Test --> Deploy
    ;

    var diag = try parser.parse(std.testing.allocator, src);
    defer diag.deinit(std.testing.allocator);

    var layout = try FlowchartLayout.solve(std.testing.allocator, &diag, .{});
    defer layout.deinit(std.testing.allocator);

    const svg_out = try layout.renderSvg(std.testing.allocator);
    defer std.testing.allocator.free(svg_out);

    try std.testing.expect(std.mem.indexOf(u8, svg_out, "<svg") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Build Pipeline") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Compile") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Run Tests") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Deploy Prod") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "zig-diagram-subgraph-box") != null);
}

test "complete LR hints position long-edge bends once and stale hints preserve geometry" {
    const a = std.testing.allocator;
    var diagram = try parser.parse(a, "flowchart LR\n A --> B\n B --> C\n A -->|alternate| C");
    defer diagram.deinit(a);
    var layout = try FlowchartLayout.solve(a, &diagram, .{});
    defer layout.deinit(a);
    const rows = [_]FlowchartHints.Row{
        .{ .id = "B", .y = 60 }, .{ .id = "C", .y = 100 }, .{ .id = "A", .y = 70 },
    };
    const bend: FlowchartHints.Bend = .{ .from = "A", .to = "C", .rank = 1, .y = 180, .dx = 12 };
    const hints: FlowchartHints = .{ .rows = &rows, .bends = &.{bend} };
    try std.testing.expectError(error.OutOfMemory, layout.applyHints(std.testing.failing_allocator, hints));
    const automatic = try layout.renderSvg(a);
    defer a.free(automatic);
    for ([_]FlowchartHints{
        .{ .rows = &rows },
        .{ .rows = &.{ rows[0], rows[0], rows[2] }, .bends = hints.bends },
        .{ .rows = &.{ rows[0], rows[1], .{ .id = "new", .y = 70 } }, .bends = hints.bends },
        .{ .rows = &.{ rows[0], rows[1], .{ .id = "A", .y = 1 } }, .bends = hints.bends },
        .{ .rows = &.{ rows[0], rows[1], .{ .id = "A", .y = std.math.nan(f32) } }, .bends = hints.bends },
    }) |stale| try std.testing.expect(!try layout.applyHints(a, stale));
    for ([_]FlowchartHints.Bend{
        .{ .from = "A", .to = "C", .rank = 2, .y = 180 },
        .{ .from = "C", .to = "A", .rank = 1, .y = 180 },
        .{ .from = "A", .to = "C", .rank = 1, .y = 66 },
        .{ .from = "A", .to = "C", .rank = 1, .y = 180, .dx = std.math.inf(f32) },
        .{ .from = "A", .to = "C", .rank = 1, .y = 180, .dx = -500 },
    }) |bad| try std.testing.expect(!try layout.applyHints(a, .{ .rows = &rows, .bends = &.{bad} }));
    const unchanged = try layout.renderSvg(a);
    defer a.free(unchanged);
    try std.testing.expectEqualStrings(automatic, unchanged);
    for (0..2) |_| {
        try std.testing.expect(try layout.applyHints(a, hints));
        const nodes = layout.graph.nodes.items;
        try std.testing.expectEqual(@as(f32, 70), nodes[0].y);
        try std.testing.expect(nodes[3].is_dummy);
        try std.testing.expectEqual(nodes[1].x + 12, nodes[3].x);
        try std.testing.expectEqual(@as(f32, 180), nodes[3].y);
        try std.testing.expectEqual(@as(f32, 216), layout.total_height);
    }
    const changed = try layout.renderSvg(a);
    defer a.free(changed);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, changed, ">alternate</text>"));
    try std.testing.expect(!std.mem.eql(u8, automatic, changed));
}

test "unsupported graphs keep the automatic solution" {
    const a = std.testing.allocator;
    for ([_][]const u8{
        "graph TD\n A --> B",
        "graph LR\n A --> B\n A --> A",
        "graph LR\n A --> B\n A --> B",
        "graph LR\n A --> B\n B --> A",
        "graph LR\n subgraph group\n A --> B\n end",
    }) |source| {
        var diagram = try parser.parse(a, source);
        defer diagram.deinit(a);
        var layout = try FlowchartLayout.solve(a, &diagram, .{});
        defer layout.deinit(a);
        try std.testing.expect(!try layout.applyHints(a, .{ .rows = &.{ .{ .id = "A", .y = 120 }, .{ .id = "B", .y = 90 } } }));
    }
}
