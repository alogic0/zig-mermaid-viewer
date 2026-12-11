//! Mermaid entity declarations, attribute rows and crow's-foot relationships.
const std = @import("std");
const graph = @import("flowchart_parser.zig");
const syntax = @import("graph_syntax.zig");

pub const ErDiagram = graph.FlowchartDiagram;
pub const Limits = syntax.Limits;
const trim = syntax.trim;
const eq = std.mem.eql;

const Name = struct { text: []const u8, rest: []const u8 };

fn entityName(input: []const u8) !Name {
    if (input.len == 0) return error.InvalidSyntax;
    if (input[0] == '"') {
        const end = std.mem.indexOfScalarPos(u8, input, 1, '"') orelse return error.InvalidSyntax;
        if (trim(input[1..end]).len == 0) return error.InvalidSyntax;
        return .{ .text = input[1..end], .rest = trim(input[end + 1 ..]) };
    }
    if (!std.ascii.isAlphabetic(input[0]) and input[0] != '_') return error.InvalidSyntax;
    var end: usize = 1;
    while (end < input.len and (std.ascii.isAlphanumeric(input[end]) or input[end] == '_' or input[end] == '-')) : (end += 1) {}
    return .{ .text = input[0..end], .rest = trim(input[end..]) };
}

fn entityIndex(diagram: *ErDiagram, allocator: std.mem.Allocator, name: []const u8, limits: Limits) !u32 {
    if (diagram.findNodeByName(name)) |id| return id;
    if (diagram.nodes.items.len >= limits.max_nodes) return error.LimitExceeded;
    const id = try diagram.getOrAddNode(allocator, name, null, null, null);
    try diagram.class_boxes.append(allocator, .{ .kind = .entity });
    return id;
}

fn validAttributeToken(token: []const u8, is_type: bool) bool {
    var word = token;
    if (is_type and std.mem.endsWith(u8, word, "?")) word = word[0 .. word.len - 1];
    if (!is_type and std.mem.startsWith(u8, word, "*")) word = word[1..];
    if (word.len == 0 or !std.ascii.isAlphabetic(word[0])) return false;
    for (word[1..]) |c| {
        if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "-_()[]", c) == null) return false;
    }
    return true;
}

fn addAttribute(allocator: std.mem.Allocator, box: *graph.ClassBox, line: []const u8) !void {
    var fields = line;
    if (std.mem.indexOfScalar(u8, line, '"')) |first| {
        if (first == 0 or !std.ascii.isWhitespace(line[first - 1]) or line[line.len - 1] != '"' or first == line.len - 1 or
            std.mem.indexOfScalar(u8, line[first + 1 .. line.len - 1], '"') != null) return error.InvalidSyntax;
        fields = trim(line[0..first]);
    }
    var words = std.mem.tokenizeAny(u8, fields, " \t");
    if (!validAttributeToken(words.next() orelse return error.InvalidSyntax, true)) return error.InvalidSyntax;
    if (!validAttributeToken(words.next() orelse return error.InvalidSyntax, false)) return error.InvalidSyntax;
    const keys = words.rest();
    if (keys.len != 0) {
        var split = std.mem.splitScalar(u8, keys, ',');
        while (split.next()) |raw| {
            const key = trim(raw);
            if (!eq(u8, key, "PK") and !eq(u8, key, "FK") and !eq(u8, key, "UK")) return error.InvalidSyntax;
        }
    }
    try box.attributes.append(allocator, line);
}

fn cardinality(marker: []const u8, left: bool) !graph.Cardinality {
    for ([_][]const u8{ "||", if (left) "|o" else "o|", if (left) "}|" else "|{", if (left) "}o" else "o{" }, [_]graph.Cardinality{ .one, .zero_or_one, .one_or_more, .zero_or_more }) |expected, result| {
        if (eq(u8, marker, expected)) return result;
    }
    return error.InvalidSyntax;
}

fn relationLabel(input: []const u8) ![]const u8 {
    if (input.len == 0 or input[0] != ':') return error.InvalidSyntax;
    const label = trim(input[1..]);
    if (label.len == 0) return error.InvalidSyntax;
    if (label[0] == '"') {
        if (label.len < 2 or label[label.len - 1] != '"' or std.mem.indexOfScalar(u8, label[1 .. label.len - 1], '"') != null) return error.InvalidSyntax;
        return label[1 .. label.len - 1];
    }
    for (label) |c| {
        if (c < 0x80 and !std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "_-", c) == null) return error.InvalidSyntax;
    }
    return label;
}

/// Attribute and entity names borrow source bytes. A rejected line releases the
/// entire candidate, so the caller can present the original fence intact.
pub fn parse(allocator: std.mem.Allocator, source: []const u8, limits: Limits) !ErDiagram {
    try syntax.validateText(source);
    var diagram = ErDiagram.init();
    errdefer diagram.deinit(allocator);
    var lines = std.mem.splitScalar(u8, std.mem.trimStart(u8, source, " \t\r\n"), '\n');
    if (!eq(u8, trim(lines.next() orelse ""), "erDiagram")) return error.InvalidSyntax;
    var open_entity: ?u32 = null;
    while (lines.next()) |raw| {
        const line = trim(raw);
        if (std.mem.startsWith(u8, line, "%%{")) return error.InvalidSyntax;
        if (line.len == 0 or std.mem.startsWith(u8, line, "%%")) continue;
        if (open_entity) |index| {
            if (eq(u8, line, "}")) open_entity = null else try addAttribute(allocator, &diagram.class_boxes.items[index], line);
            continue;
        }
        const first = try entityName(line);
        const rest = first.rest;
        if (line[0] != '"' and eq(u8, first.text, "direction")) {
            diagram.direction = graph.Direction.parse(rest) orelse return error.InvalidSyntax;
            continue;
        }
        const left = try entityIndex(&diagram, allocator, first.text, limits);
        if (rest.len == 0) continue;
        if (rest[0] == '{') {
            if (rest.len == 1) {
                open_entity = left;
            } else {
                if (rest[rest.len - 1] != '}') return error.InvalidSyntax;
                const attr = trim(rest[1 .. rest.len - 1]);
                if (attr.len != 0) try addAttribute(allocator, &diagram.class_boxes.items[left], attr);
            }
            continue;
        }
        if (rest.len < 6) return error.InvalidSyntax;
        const from = try cardinality(rest[0..2], true);
        const to = try cardinality(rest[4..6], false);
        const stroke: graph.LinkStroke = if (eq(u8, rest[2..4], "--")) .solid else if (eq(u8, rest[2..4], "..")) .dotted else return error.InvalidSyntax;
        const second = try entityName(trim(rest[6..]));
        const label = try relationLabel(second.rest);
        if (diagram.links.items.len >= limits.max_edges) return error.LimitExceeded;
        const right = try entityIndex(&diagram, allocator, second.text, limits);
        try diagram.links.append(allocator, .{ .from = left, .to = right, .text = label, .stroke = stroke, .head = .none, .cardinality = .{ .from = from, .to = to } });
    }
    if (open_entity != null) return error.InvalidSyntax;
    if (diagram.nodes.items.len == 0) return error.EmptyDiagram;
    return diagram;
}

test "ER identifiers, optional attributes and identifying relationships" {
    const a = std.testing.allocator;
    const source =
        \\erDiagram
        \\ direction LR
        \\ CUSTOMER ||--o{ LINE-ITEM : "placed & received"
        \\ LINE-ITEM }|..o| "Shipping Address" : uses
        \\ CUSTOMER {
        \\   int *id
        \\   varchar(32) email UK "address <primary>"
        \\   string[] aliases
        \\   string? nickname
        \\   int legacyId PK, FK
        \\ }
        \\ LINE-ITEM { int quantity }
        \\ %% A disconnected entity
        \\ ARCHIVE
    ;
    var diagram = try parse(a, source, .{});
    defer diagram.deinit(a);
    try std.testing.expectEqual(graph.Direction.left_to_right, diagram.direction);
    try std.testing.expectEqual(@as(usize, 4), diagram.nodes.items.len);
    try std.testing.expectEqual(@as(usize, 2), diagram.links.items.len);
    try std.testing.expectEqualStrings("Shipping Address", diagram.nodes.items[2].id_name);
    try std.testing.expectEqualStrings("placed & received", diagram.links.items[0].text);
    try std.testing.expectEqual(graph.LinkStroke.dotted, diagram.links.items[1].stroke);
    try std.testing.expectEqual(@as(usize, 5), diagram.class_boxes.items[0].attributes.items.len);
    try std.testing.expectEqualStrings("varchar(32) email UK \"address <primary>\"", diagram.class_boxes.items[0].attributes.items[1]);
}

test "ER left and right markers distinguish every cardinality independently" {
    const a = std.testing.allocator;
    const markers = [_]struct { left: []const u8, right: []const u8, kind: graph.Cardinality }{
        .{ .left = "||", .right = "||", .kind = .one },         .{ .left = "|o", .right = "o|", .kind = .zero_or_one },
        .{ .left = "}|", .right = "|{", .kind = .one_or_more }, .{ .left = "}o", .right = "o{", .kind = .zero_or_more },
    };
    for (markers) |left| {
        for (markers) |right| {
            const source = try std.fmt.allocPrint(a, "  erDiagram\r\n A{s}..{s}B : test\r\n", .{ left.left, right.right });
            defer a.free(source);
            var diagram = try parse(a, source, .{});
            defer diagram.deinit(a);
            const cards = diagram.links.items[0].cardinality.?;
            try std.testing.expectEqual(left.kind, cards.from);
            try std.testing.expectEqual(right.kind, cards.to);
        }
    }
}

test "ER rejects unsupported and malformed lines atomically and enforces admission" {
    const a = std.testing.allocator;
    for ([_][]const u8{
        "A o|--o{ B : backwards",    "A ||--}o B : backwards", "A ||->|{ B : bad",                 "A ||--o{ B",                   "A ||--o{ B :",
        "A ||--o{ B : \"unfinished", "A ||--o{ B : x; B",      "A[Account]",                       "A {\n int id\n",               "A {\n name\n}",
        "A { string id BAD }",       "A { int id PK, }",       "A { int id PK \"comment\" text }", "A { int id PK \"unfinished }", "style A fill:red",
        "classDef table fill:red",   "%%{init: {}}%%",         "direction UP",                     "A only one to many B : x",
    }) |bad| {
        const source = try std.fmt.allocPrint(a, "erDiagram\nOk\n{s}", .{bad});
        defer a.free(source);
        try std.testing.expectError(error.InvalidSyntax, parse(a, source, .{}));
    }
    const source = "erDiagram\nA ||--o{ B : creates";
    try std.testing.expectError(error.LimitExceeded, parse(a, source, .{ .max_nodes = 1 }));
    try std.testing.expectError(error.LimitExceeded, parse(a, source, .{ .max_edges = 0 }));
    try std.testing.checkAllAllocationFailures(a, struct {
        fn check(allocator: std.mem.Allocator) !void {
            var d = try parse(allocator, "erDiagram\nA { int id PK }\nA ||--o{ B : creates", .{});
            defer d.deinit(allocator);
        }
    }.check, .{});
}
