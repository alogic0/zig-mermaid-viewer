//! Zig Mermaid Viewer & Diagram Typesetter
//!
//! A native, local-first diagram rendering engine in pure Zig.
const std = @import("std");

pub const version = "0.1.0";

test "root sanity check" {
    try std.testing.expectEqualStrings("0.1.0", version);
}
