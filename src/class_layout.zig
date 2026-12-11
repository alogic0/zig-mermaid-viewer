//! UML class compartments and generalization arrowheads for the graph layout.
const Box = @import("flowchart_parser.zig").ClassBox;
const Font = @import("font_metrics.zig").Font;

pub const Size = struct { width: f32, height: f32 };

pub fn measure(font: Font, name: []const u8, box: Box, padding_x: f32, padding_y: f32) Size {
    var width = font.stringWidth(name);
    var height = font.lineHeight() + 2 * padding_y;
    for ([_][]const []const u8{ box.attributes.items, box.methods.items }) |members| {
        if (members.len == 0) continue;
        for (members) |member| width = @max(width, font.stringWidth(member));
        height += 2 * padding_y + @as(f32, @floatFromInt(members.len)) * font.lineHeight();
    }
    return .{ .width = @max(70, width + 2 * padding_x), .height = height };
}

pub fn draw(sink: anytype, node: anytype, name: []const u8, box: Box, font: Font, padding_x: f32, padding_y: f32) !void {
    const left = node.x - node.width / 2;
    const top = node.y - node.height / 2;
    try sink.rect(left, top, node.width, node.height, 0, 0, "zig-diagram-node-box");
    try sink.textSingleLine(node.x, top + padding_y + font.baselineOffset(), .middle, if (box.kind == .entity) "zig-diagram-label zig-diagram-er-name" else "zig-diagram-label zig-diagram-class-name", name);
    var row_top = top + 2 * padding_y + font.lineHeight();
    for ([_][]const []const u8{ box.attributes.items, box.methods.items }) |members| {
        if (members.len == 0) continue;
        try sink.line(left, row_top, left + node.width, row_top, if (box.kind == .entity) "zig-diagram-edge-line zig-diagram-er-divider" else "zig-diagram-edge-line zig-diagram-class-divider", null);
        row_top += padding_y;
        for (members) |member| {
            try sink.textSingleLine(left + padding_x, row_top + font.baselineOffset(), .start, if (box.kind == .entity) "zig-diagram-label zig-diagram-er-attribute" else "zig-diagram-label zig-diagram-class-member", member);
            row_top += font.lineHeight();
        }
        row_top += padding_y;
    }
}

/// Use the final Bézier tangent to orient the hollow triangle toward the parent.
pub fn drawInheritance(sink: anytype, x: f32, y: f32, tangent_x: f32, tangent_y: f32) !void {
    const length = @sqrt(tangent_x * tangent_x + tangent_y * tangent_y);
    if (length == 0) return;
    const ux = tangent_x / length;
    const uy = tangent_y / length;
    const bx = x - ux * 13;
    const by = y - uy * 13;
    const points = [_][2]f32{ .{ x, y }, .{ bx - uy * 6, by + ux * 6 }, .{ bx + uy * 6, by - ux * 6 } };
    try sink.polygon(&points, "zig-diagram-node-box zig-diagram-inheritance");
}
