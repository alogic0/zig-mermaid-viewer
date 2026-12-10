//! Shared lexical rules and budgets for the strict Mermaid graph parsers.
const std = @import("std");

pub const Limits = struct { max_nodes: usize = 128, max_edges: usize = 256 };

pub fn trim(text: []const u8) []const u8 {
    return std.mem.trim(u8, text, " \t\r");
}

pub fn identifier(text: []const u8) []const u8 {
    if (text.len == 0 or !(std.ascii.isAlphabetic(text[0]) or text[0] == '_')) return text[0..0];
    var end: usize = 1;
    while (end < text.len and (std.ascii.isAlphanumeric(text[end]) or text[end] == '_')) : (end += 1) {}
    return text[0..end];
}

pub fn validateText(source: []const u8) !void {
    if (!std.unicode.utf8ValidateSlice(source)) return error.InvalidSyntax;
    for (source) |c| if (c < 0x20 and c != '\n' and c != '\r' and c != '\t') return error.InvalidSyntax;
}
