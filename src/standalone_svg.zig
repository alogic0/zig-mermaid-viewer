//! Optional print styling and a measured header for an owned scene.
//! The only caller-controlled strings are text, never markup or CSS.
const std = @import("std");
const SvgWriter = @import("svg.zig").SvgWriter;
const Font = @import("font_metrics.zig").Font;

pub const Options = struct {
    pub const Stroke = enum { solid, dotted, thick };
    pub const LegendItem = struct { stroke: Stroke, label: []const u8 };
    title: []const u8,
    caption: []const u8 = "",
    description: []const u8 = "",
    legend: []const LegendItem = &.{},
};

const stylesheet =
    \\<style>
    \\ .zig-diagram-export {color:#183247;font:14px Arial,"Liberation Sans",sans-serif}
    \\ .zig-diagram-export text {fill:currentColor}
    \\ .zig-diagram-export .zig-diagram-paper {fill:#fff}
    \\ .zig-diagram-export .zig-diagram-heading {font-size:20px;font-weight:bold}
    \\ .zig-diagram-export .zig-diagram-caption {fill:#475d70}
    \\ .zig-diagram-export .zig-diagram-rule {stroke:#cedae3}
    \\ .zig-diagram-export .zig-diagram-node-box {stroke:#286481;stroke-width:1.5;fill:#eef7fc}
    \\ .zig-diagram-export .zig-diagram-subgraph-box {stroke:#b0c6d4;fill:#f8fafc}
    \\ .zig-diagram-export .zig-diagram-note-box {stroke:#927234;fill:#fff8da}
    \\ .zig-diagram-export .zig-diagram-activation {stroke:#286481;fill:#d9eaf4}
    \\ .zig-diagram-export .zig-diagram-lifeline {stroke:#637b8c}
    \\ .zig-diagram-export .zig-diagram-edge-line {stroke:#34556e;stroke-width:1.6;fill:none}
    \\ .zig-diagram-export .zig-diagram-edge-dotted {stroke-dasharray:2 4;stroke-linecap:round}
    \\ .zig-diagram-export .zig-diagram-edge-thick {stroke-width:3}
    \\ .zig-diagram-export .zig-diagram-arrow {fill:#34556e}
    \\ .zig-diagram-export .zig-diagram-arrow-open,.zig-diagram-export .zig-diagram-cross {fill:none;stroke:#34556e;stroke-width:1.6}
    \\ .zig-diagram-export .zig-diagram-edge-label {paint-order:stroke;stroke:#fff;stroke-width:4;stroke-linejoin:round}
    \\</style>
    \\
;

fn validate(text: []const u8, single_line: bool) !void {
    const view = std.unicode.Utf8View.init(text) catch return error.InvalidText;
    var it = view.iterator();
    while (it.nextCodepoint()) |cp| {
        if (cp == 0xfffe or cp == 0xffff) return error.InvalidText;
        if (cp < 32 and (single_line or (cp != '\n' and cp != '\r' and cp != '\t'))) return error.InvalidText;
    }
}

const margin = 24;
const sample = 32;
const gap = 12;
const between = 24;

fn itemWidth(item: Options.LegendItem) f32 {
    return sample + gap + Font.init(14).stringWidth(item.label);
}

/// Open the paper and diagram groups. Size the viewBox to the widest row.
pub fn begin(allocator: std.mem.Allocator, svg: *SvgWriter, scene_width: f32, scene_height: f32, options: Options) !void {
    if (std.mem.trim(u8, options.title, " ").len == 0) return error.EmptyTitle;
    try validate(options.title, true);
    try validate(options.caption, true);
    try validate(options.description, false);

    var description = std.Io.Writer.Allocating.init(allocator);
    defer description.deinit();
    try description.writer.writeAll(options.caption);
    if (options.description.len != 0) {
        if (options.caption.len != 0) try description.writer.writeByte('\n');
        try description.writer.writeAll(options.description);
    }
    var seen: std.EnumSet(Options.Stroke) = .{};
    var legend_width: f32 = 0;
    for (options.legend) |item| {
        if (seen.contains(item.stroke) or std.mem.trim(u8, item.label, " ").len == 0) return error.InvalidLegend;
        try validate(item.label, true);
        seen.insert(item.stroke);
        if (legend_width > 0) legend_width += between;
        legend_width += itemWidth(item);
        if (description.written().len != 0) try description.writer.writeByte('\n');
        try description.writer.print("{s} line means {s}.", .{ @tagName(item.stroke), item.label });
    }

    // Allow for the heading's bold weight. The metrics use the regular face.
    const heading_width = Font.init(20).stringWidth(options.title) * 1.2;
    const caption_width = Font.init(14).stringWidth(options.caption);
    const width = @ceil(@max(scene_width, heading_width, caption_width, legend_width) + 2 * margin);
    var y: f32 = margin + 18;
    if (options.caption.len > 0) y += 24;
    if (options.legend.len > 0) y += 30;
    const top = y + 22;
    const height = @ceil(top + scene_height + 12);
    try svg.startSvgWithDescription(width, height, .{ .title = options.title, .text = description.written() });
    try svg.writer.writer.writeAll(stylesheet);
    try svg.startGroup("zig-diagram-export");
    try svg.writeStandardDefs();
    try svg.rect(0, 0, width, height, 0, 0, "zig-diagram-paper");
    try svg.textSingleLine(margin, margin + 18, .start, "zig-diagram-heading", options.title);
    if (options.caption.len > 0) try svg.textSingleLine(margin, margin + 42, .start, "zig-diagram-caption", options.caption);
    if (options.legend.len > 0) {
        try svg.startGroup("zig-diagram-legend");
        var x: f32 = margin;
        for (options.legend) |item| {
            const class = switch (item.stroke) {
                .solid => "zig-diagram-edge-line",
                .dotted => "zig-diagram-edge-line zig-diagram-edge-dotted",
                .thick => "zig-diagram-edge-line zig-diagram-edge-thick",
            };
            try svg.line(x, y - 5, x + sample, y - 5, class, null);
            try svg.textSingleLine(x + sample + gap, y, .start, "zig-diagram-legend-label", item.label);
            x += itemWidth(item) + between;
        }
        try svg.endGroup();
    }
    try svg.line(margin, y + 16, width - margin, y + 16, "zig-diagram-rule", null);
    try svg.writer.writer.print("  <g transform=\"translate({d:.1} {d:.1})\">\n", .{ (width - scene_width) / 2, top });
}

pub fn end(svg: *SvgWriter) !void {
    try svg.endGroup();
    try svg.endGroup();
    try svg.endSvg();
}
