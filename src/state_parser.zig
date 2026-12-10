//! Flat Mermaid stateDiagram-v2 syntax with source-borrowed state and event names.
const std = @import("std");
const graph = @import("flowchart_parser.zig");
const syntax = @import("graph_syntax.zig");
const trim = syntax.trim;
const identifier = syntax.identifier;

pub const StateDiagram = graph.FlowchartDiagram;
pub const Limits = syntax.Limits;
const pseudo = "[*]";

fn stateIndex(diagram: *StateDiagram, allocator: std.mem.Allocator, id: []const u8, label: ?[]const u8, shape: graph.NodeShape, limits: Limits) !u32 {
    if (diagram.findNodeByName(id)) |index| {
        const node = &diagram.nodes.items[index];
        if (label) |new_label| {
            if (!std.mem.eql(u8, node.label, id) and !std.mem.eql(u8, node.label, new_label)) return error.InvalidSyntax;
            node.label = new_label;
        }
        return index;
    }
    if (diagram.nodes.items.len >= limits.max_nodes) return error.LimitExceeded;
    return diagram.getOrAddNode(allocator, id, label, shape, null);
}

fn endpoint(text: []const u8) []const u8 {
    return if (std.mem.startsWith(u8, text, pseudo)) text[0..pseudo.len] else identifier(text);
}

fn endpointIndex(diagram: *StateDiagram, allocator: std.mem.Allocator, id: []const u8, is_source: bool, limits: Limits) !u32 {
    if (std.mem.eql(u8, id, pseudo)) {
        return if (is_source)
            stateIndex(diagram, allocator, "[*]:start", "", .state_start, limits)
        else
            stateIndex(diagram, allocator, "[*]:end", "", .state_end, limits);
    }
    return stateIndex(diagram, allocator, id, null, .rounded_rectangle, limits);
}

fn declare(diagram: *StateDiagram, allocator: std.mem.Allocator, text: []const u8, limits: Limits) !void {
    var id = text;
    var label: ?[]const u8 = null;
    if (std.mem.startsWith(u8, text, "\"")) {
        const closing = std.mem.indexOfScalarPos(u8, text, 1, '"') orelse return error.InvalidSyntax;
        label = text[1..closing];
        if (trim(label.?).len == 0) return error.InvalidSyntax;
        const tail = trim(text[closing + 1 ..]);
        if (!std.mem.eql(u8, identifier(tail), "as")) return error.InvalidSyntax;
        id = trim(tail[2..]);
    }
    if (id.len == 0 or identifier(id).len != id.len) return error.InvalidSyntax;
    _ = try stateIndex(diagram, allocator, id, label, .rounded_rectangle, limits);
}

pub fn parse(allocator: std.mem.Allocator, source: []const u8, limits: Limits) !StateDiagram {
    try syntax.validateText(source);
    var diagram = StateDiagram.init();
    errdefer diagram.deinit(allocator);
    var lines = std.mem.splitScalar(u8, std.mem.trimStart(u8, source, " \t\r\n"), '\n');
    if (!std.mem.eql(u8, trim(lines.next() orelse ""), "stateDiagram-v2")) return error.InvalidSyntax;
    while (lines.next()) |raw| {
        const line = trim(raw);
        if (std.mem.startsWith(u8, line, "%%{")) return error.InvalidSyntax;
        if (line.len == 0 or std.mem.startsWith(u8, line, "%%")) continue;
        const id = endpoint(line);
        if (id.len == 0) return error.InvalidSyntax;
        const rest = trim(line[id.len..]);
        if (std.mem.eql(u8, id, "direction")) {
            diagram.direction = graph.Direction.parse(rest) orelse return error.InvalidSyntax;
        } else if (std.mem.eql(u8, id, "state")) {
            try declare(&diagram, allocator, rest, limits);
        } else if (std.mem.startsWith(u8, rest, "-->")) {
            const destination = trim(rest[3..]);
            const target = endpoint(destination);
            if (target.len == 0) return error.InvalidSyntax;
            const tail = trim(destination[target.len..]);
            if (tail.len > 0 and tail[0] != ':') return error.InvalidSyntax;
            const label = if (tail.len == 0) "" else trim(tail[1..]);
            if (tail.len != 0 and (label.len == 0 or std.mem.indexOfScalar(u8, label, ';') != null)) return error.InvalidSyntax;
            if (diagram.links.items.len >= limits.max_edges) return error.LimitExceeded;
            const from = try endpointIndex(&diagram, allocator, id, true, limits);
            const to = try endpointIndex(&diagram, allocator, target, false, limits);
            try diagram.links.append(allocator, .{ .from = from, .to = to, .head = .arrow, .stroke = .solid, .text = label });
        } else {
            if (std.mem.eql(u8, id, pseudo)) return error.InvalidSyntax;
            var label: ?[]const u8 = null;
            if (rest.len != 0) {
                if (rest[0] != ':') return error.InvalidSyntax;
                label = trim(rest[1..]);
                if (label.?.len == 0 or std.mem.indexOfScalar(u8, label.?, ';') != null) return error.InvalidSyntax;
            }
            _ = try stateIndex(&diagram, allocator, id, label, .rounded_rectangle, limits);
        }
    }
    if (diagram.nodes.items.len == 0) return error.EmptyDiagram;
    return diagram;
}

test "state aliases resolve whether declared before or after transitions" {
    const source =
        \\stateDiagram-v2
        \\ direction LR
        \\ %% Choose an action
        \\ [*] --> Idle
        \\ Idle --> Reading : open
        \\ state "Reading & validating" as Reading
        \\ Reading --> Reading : retry
        \\ Reading --> [*] : done
        \\ Idle --> [*] : skip
        \\ state Cancelled
        \\ Cancelled : Cancelled by reader
        \\ Cancelled --> [*]
    ;
    const a = std.testing.allocator;
    var diagram = try parse(a, source, .{});
    defer diagram.deinit(a);
    try std.testing.expectEqual(@as(usize, 5), diagram.nodes.items.len);
    try std.testing.expectEqual(@as(usize, 6), diagram.links.items.len);
    try std.testing.expectEqual(graph.Direction.left_to_right, diagram.direction);
    try std.testing.expectEqual(graph.NodeShape.state_start, diagram.nodes.items[diagram.links.items[0].from].shape);
    const end = diagram.links.items[3].to;
    try std.testing.expectEqual(graph.NodeShape.state_end, diagram.nodes.items[end].shape);
    try std.testing.expectEqual(end, diagram.links.items[4].to);
    try std.testing.expectEqual(end, diagram.links.items[5].to);
    const reading = diagram.links.items[1].to;
    try std.testing.expectEqualStrings("Reading & validating", diagram.nodes.items[reading].label);
    try std.testing.expectEqual(reading, diagram.links.items[2].from);
    try std.testing.expectEqual(reading, diagram.links.items[2].to);
    try std.testing.expectEqualStrings("retry", diagram.links.items[2].text);
    try std.testing.expectEqualStrings("Cancelled by reader", diagram.nodes.items[diagram.findNodeByName("Cancelled").?].label);
}

test "state grammar rejects unsupported or malformed documents as a whole" {
    const a = std.testing.allocator;
    for ([_][]const u8{
        "state Group {\n[*] --> A\n}",                  "state Group\n{\nA\n--\nB\n}", "--",                            "state Branch <<choice>>",
        "state \"Alias\" as X\n X : Conflicting label", "state \"Unclosed as X",       "state \"Alias\" as X trailing", "state \"\" as X",
        "[*]",                                          "[*] : text",                  "A -->",                         "A --> B --> C",
        "A --> B :",                                    "A --> B; B --> C",            "state A : Caption",             "note right of A",
        "classDef style fill:red",                      "direction side",              "%%{init: {}}%%",
    }) |body| {
        const source = try std.fmt.allocPrint(a, "stateDiagram-v2\nValid\n{s}", .{body});
        defer a.free(source);
        try std.testing.expectError(error.InvalidSyntax, parse(a, source, .{}));
    }
    try std.testing.expectError(error.EmptyDiagram, parse(a, "stateDiagram-v2\n %% example", .{}));
    try std.testing.expectError(error.LimitExceeded, parse(a, "stateDiagram-v2\n[*] --> A\nA --> [*]", .{ .max_nodes = 2 }));
    try std.testing.expectError(error.LimitExceeded, parse(a, "stateDiagram-v2\nA --> B\nB --> B", .{ .max_edges = 1 }));
}
