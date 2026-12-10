//! Line-oriented Mermaid class diagrams with source-borrowed names and members.
const std = @import("std");
const graph = @import("flowchart_parser.zig");

pub const ClassDiagram = graph.FlowchartDiagram;
pub const Limits = struct { max_nodes: usize = 128, max_edges: usize = 256 };

fn trim(text: []const u8) []const u8 {
    return std.mem.trim(u8, text, " \t\r");
}

fn identifier(text: []const u8) []const u8 {
    if (text.len == 0 or !(std.ascii.isAlphabetic(text[0]) or text[0] == '_')) return text[0..0];
    var end: usize = 1;
    while (end < text.len and (std.ascii.isAlphanumeric(text[end]) or text[end] == '_')) : (end += 1) {}
    return text[0..end];
}

fn classIndex(diagram: *ClassDiagram, allocator: std.mem.Allocator, name: []const u8, limits: Limits) !u32 {
    if (diagram.findNodeByName(name)) |index| return index;
    if (diagram.nodes.items.len >= limits.max_nodes) return error.LimitExceeded;
    const index = try diagram.getOrAddNode(allocator, name, null, null, null);
    try diagram.class_boxes.append(allocator, .{});
    return index;
}

fn addMember(box: *graph.ClassBox, allocator: std.mem.Allocator, text: []const u8) !void {
    var signature = text;
    if (signature.len > 0 and std.mem.indexOfScalar(u8, "+-#~", signature[0]) != null) signature = trim(signature[1..]);
    if (identifier(signature).len == 0) return error.InvalidSyntax;
    var in_parameters = false;
    var method = false;
    for (signature) |c| {
        switch (c) {
            '(' => {
                if (method) return error.InvalidSyntax;
                method = true;
                in_parameters = true;
            },
            ')' => {
                if (!in_parameters) return error.InvalidSyntax;
                in_parameters = false;
            },
            'a'...'z', 'A'...'Z', '0'...'9', '_', ' ', '\t', ':', '.', '~', '[', ']', '*', '$' => {},
            ',' => if (!in_parameters) return error.InvalidSyntax,
            else => return error.InvalidSyntax,
        }
    }
    if (in_parameters) return error.InvalidSyntax;
    if (method) try box.methods.append(allocator, text) else try box.attributes.append(allocator, text);
}

const Relationship = struct {
    symbol: []const u8,
    head: graph.ArrowHead,
    reverse: bool = false,
};
const relationships = [_]Relationship{
    .{ .symbol = "<|--", .head = .inheritance, .reverse = true },
    .{ .symbol = "--|>", .head = .inheritance },
    .{ .symbol = "-->", .head = .arrow },
    .{ .symbol = "<--", .head = .arrow, .reverse = true },
    .{ .symbol = "--", .head = .none },
};

/// Parse a complete diagram atomically. Unsupported statements and malformed
/// declarations reject the candidate so hosts can display the original fence.
pub fn parse(allocator: std.mem.Allocator, source: []const u8, limits: Limits) !ClassDiagram {
    if (!std.unicode.utf8ValidateSlice(source)) return error.InvalidSyntax;
    for (source) |c| if (c < 0x20 and c != '\n' and c != '\r' and c != '\t') return error.InvalidSyntax;
    var diagram = ClassDiagram.init();
    errdefer diagram.deinit(allocator);
    var lines = std.mem.splitScalar(u8, std.mem.trimStart(u8, source, " \t\r\n"), '\n');
    if (!std.mem.eql(u8, trim(lines.next() orelse ""), "classDiagram")) return error.InvalidSyntax;
    var open_class: ?u32 = null;
    while (lines.next()) |raw| {
        const line = trim(raw);
        if (std.mem.startsWith(u8, line, "%%{")) return error.InvalidSyntax;
        if (line.len == 0 or std.mem.startsWith(u8, line, "%%")) continue;
        if (open_class) |index| {
            if (std.mem.eql(u8, line, "}")) {
                open_class = null;
            } else {
                try addMember(&diagram.class_boxes.items[index], allocator, line);
            }
            continue;
        }
        const first = identifier(line);
        if (first.len == 0) return error.InvalidSyntax;
        const rest = trim(line[first.len..]);
        if (std.mem.eql(u8, first, "direction")) {
            diagram.direction = graph.Direction.parse(rest) orelse return error.InvalidSyntax;
        } else if (std.mem.eql(u8, first, "class")) {
            const name = identifier(rest);
            if (name.len == 0) return error.InvalidSyntax;
            const index = try classIndex(&diagram, allocator, name, limits);
            const body = trim(rest[name.len..]);
            if (body.len == 0) continue;
            if (body[0] != '{') return error.InvalidSyntax;
            if (body.len == 1) {
                open_class = index;
            } else {
                if (body[body.len - 1] != '}') return error.InvalidSyntax;
                const member = trim(body[1 .. body.len - 1]);
                if (member.len != 0) try addMember(&diagram.class_boxes.items[index], allocator, member);
            }
        } else if (std.mem.startsWith(u8, rest, ":")) {
            const index = try classIndex(&diagram, allocator, first, limits);
            try addMember(&diagram.class_boxes.items[index], allocator, trim(rest[1..]));
        } else {
            const relation = for (relationships) |candidate| {
                if (std.mem.startsWith(u8, rest, candidate.symbol)) break candidate;
            } else return error.InvalidSyntax;
            const target = trim(rest[relation.symbol.len..]);
            const second = identifier(target);
            if (second.len == 0) return error.InvalidSyntax;
            const tail = trim(target[second.len..]);
            if (tail.len != 0 and tail[0] != ':') return error.InvalidSyntax;
            const label = if (tail.len == 0) "" else trim(tail[1..]);
            if (tail.len != 0 and (label.len == 0 or std.mem.indexOfScalar(u8, label, ';') != null)) return error.InvalidSyntax;
            if (diagram.links.items.len >= limits.max_edges) return error.LimitExceeded;
            const left = try classIndex(&diagram, allocator, first, limits);
            const right = try classIndex(&diagram, allocator, second, limits);
            if (left == right and relation.head == .inheritance) return error.InvalidSyntax;
            try diagram.links.append(allocator, .{
                .from = if (relation.reverse) right else left,
                .to = if (relation.reverse) left else right,
                .stroke = .solid,
                .head = relation.head,
                .text = label,
            });
        }
    }
    if (open_class != null) return error.InvalidSyntax;
    if (diagram.nodes.items.len == 0) return error.EmptyDiagram;
    return diagram;
}

test "class declarations and relationships share canonical classes" {
    const source =
        \\classDiagram
        \\ direction LR
        \\ Animal <|-- Duck
        \\ class Duck {
        \\   +swim(int speed) bool
        \\   -String name
        \\ }
        \\ Duck : +int age
        \\ class Pond { +fill() }
        \\ Duck-->Pond : inhabits
        \\ Pond <-- Duck : visits
        \\ Pond -- Duck
        \\ Swan --|> Animal
    ;
    const a = std.testing.allocator;
    var diagram = try parse(a, source, .{});
    defer diagram.deinit(a);
    try std.testing.expectEqual(graph.Direction.left_to_right, diagram.direction);
    try std.testing.expectEqual(@as(usize, 4), diagram.nodes.items.len);
    try std.testing.expectEqual(@as(usize, 5), diagram.links.items.len);
    const duck = diagram.findNodeByName("Duck").?;
    const parent = diagram.findNodeByName("Animal").?;
    for ([_]usize{ 0, 4 }) |index| {
        const edge = diagram.links.items[index];
        try std.testing.expectEqual(graph.ArrowHead.inheritance, edge.head);
        try std.testing.expectEqual(parent, edge.to);
    }
    try std.testing.expectEqual(duck, diagram.links.items[0].from);
    try std.testing.expectEqualStrings("-String name", diagram.class_boxes.items[duck].attributes.items[0]);
    try std.testing.expectEqualStrings("+int age", diagram.class_boxes.items[duck].attributes.items[1]);
    try std.testing.expectEqualStrings("+swim(int speed) bool", diagram.class_boxes.items[duck].methods.items[0]);
    try std.testing.expectEqualStrings("inhabits", diagram.links.items[1].text);
    try std.testing.expectEqual(duck, diagram.links.items[2].from);
    try std.testing.expectEqual(graph.ArrowHead.none, diagram.links.items[3].head);
}

test "unsupported class syntax and limit failures reject the entire diagram" {
    const a = std.testing.allocator;
    for ([_][]const u8{
        "A *-- B",             "A ..|> B",       "A \"1\" --> \"many\" B", "namespace Vehicles {", "click A callback", "class A:::custom",
        "class A {\n +member", "A -->",          "A --> B --> C",          "A --> B :",            "A <|-- A",         "class A {\n <<interface>>\n}",
        "A : +broken(",        "%%{init: {}}%%", "class A { +x; +y }",
    }) |statement| {
        const source = try std.fmt.allocPrint(a, "classDiagram\nclass Base\n{s}", .{statement});
        defer a.free(source);
        try std.testing.expectError(error.InvalidSyntax, parse(a, source, .{}));
    }
    try std.testing.expectError(error.EmptyDiagram, parse(a, "classDiagram\n %% a comment", .{}));
    try std.testing.expectError(error.LimitExceeded, parse(a, "classDiagram\n A --> B", .{ .max_nodes = 1 }));
    try std.testing.expectError(error.LimitExceeded, parse(a, "classDiagram\n A --> B\n B --> A", .{ .max_edges = 1 }));
}
