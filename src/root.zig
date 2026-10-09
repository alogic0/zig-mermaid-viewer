//! Zig Mermaid Viewer & Diagram Typesetter
//!
//! A native, local-first diagram rendering engine in pure Zig.
const std = @import("std");

pub const version = "0.1.0";

pub const font_metrics = @import("font_metrics.zig");
pub const Font = font_metrics.Font;

pub const svg = @import("svg.zig");
pub const SvgWriter = svg.SvgWriter;

test {
    _ = @import("font_metrics.zig");
    _ = @import("svg.zig");
}

test "root sanity check" {
    try std.testing.expectEqualStrings("0.1.0", version);
}
