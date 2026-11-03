//! Layout solver and SVG renderer for sequence diagrams.
//! Solves 1D dual-axis placement (lifeline columns and timeline rows) and emits clean SVG.
const std = @import("std");
const parser = @import("sequence_parser.zig");
const font_mod = @import("font_metrics.zig");
const svg_mod = @import("svg.zig");

pub const LayoutOptions = struct {
    font_size: f32 = 14.0,
    min_col_spacing: f32 = 80.0,
    participant_padding_x: f32 = 16.0,
    participant_header_height: f32 = 36.0,
    row_height: f32 = 48.0,
    activation_width: f32 = 12.0,
    margin_x: f32 = 40.0,
    margin_y: f32 = 30.0,
};

pub const ParticipantGeometry = struct {
    id: u32,
    center_x: f32,
    box_width: f32,
    box_height: f32,
    label: []const u8,
    is_actor: bool,
};

pub const ActivationSpan = struct {
    participant: u32,
    y_start: f32,
    y_end: f32,
    depth: u16,
};

pub const SequenceLayout = struct {
    diagram: *const parser.SequenceDiagram,
    options: LayoutOptions,
    font: font_mod.Font,
    participants: []ParticipantGeometry,
    total_width: f32,
    total_height: f32,
    header_bottom_y: f32,
    footer_top_y: f32,

    pub fn solve(
        allocator: std.mem.Allocator,
        diagram: *const parser.SequenceDiagram,
        options: LayoutOptions,
    ) !SequenceLayout {
        const font = font_mod.Font.init(options.font_size);
        const p_count = diagram.participants.items.len;
        if (p_count == 0) return error.EmptyDiagram;

        const part_geoms = try allocator.alloc(ParticipantGeometry, p_count);
        errdefer allocator.free(part_geoms);

        // 1. Calculate individual participant widths
        for (diagram.participants.items, 0..) |p, i| {
            const label_w = font.stringWidth(p.label);
            const box_w = @max(options.min_col_spacing, label_w + options.participant_padding_x * 2.0);
            part_geoms[i] = .{
                .id = p.id,
                .center_x = 0,
                .box_width = box_w,
                .box_height = options.participant_header_height,
                .label = p.label,
                .is_actor = p.is_actor,
            };
        }

        // 2. Measure required spacing between adjacent participants based on messages/notes between them
        var cur_x = options.margin_x + part_geoms[0].box_width / 2.0;
        part_geoms[0].center_x = cur_x;

        var i: usize = 0;
        while (i < p_count - 1) : (i += 1) {
            const p1 = &part_geoms[i];
            const p2 = &part_geoms[i + 1];

            // Base minimum distance between centers
            var min_dist = (p1.box_width + p2.box_width) / 2.0 + 20.0;

            // Check if any message between adjacent participants i and i+1 needs more room
            for (diagram.events.items) |ev| {
                if (ev == .message) {
                    const m = ev.message;
                    if ((m.from == i and m.to == i + 1) or (m.from == i + 1 and m.to == i)) {
                        const msg_w = font.stringWidth(m.text) + 40.0; // padding + arrow head
                        if (msg_w > min_dist) min_dist = msg_w;
                    }
                }
            }

            cur_x += min_dist;
            p2.center_x = cur_x;
        }

        const total_w = cur_x + part_geoms[p_count - 1].box_width / 2.0 + options.margin_x;

        // 3. Vertical timeline progression
        var title_offset: f32 = 0;
        if (diagram.title != null) {
            title_offset = 32.0;
        }

        const header_top = options.margin_y + title_offset;
        const header_bottom = header_top + options.participant_header_height;

        var cur_y = header_bottom + 24.0;

        for (diagram.events.items) |ev| {
            switch (ev) {
                .message => |m| {
                    if (m.from == m.to) {
                        // Self loop
                        cur_y += options.row_height + 16.0;
                    } else {
                        cur_y += options.row_height;
                    }
                },
                .note => |n| {
                    const note_lines = font.stringWidth(n.text);
                    const note_h = if (note_lines > 160.0) options.row_height + 14.0 else options.row_height;
                    cur_y += note_h;
                },
                .activate, .deactivate => {},
            }
        }

        const footer_top = cur_y + 16.0;
        const total_h = footer_top + options.participant_header_height + options.margin_y;

        return .{
            .diagram = diagram,
            .options = options,
            .font = font,
            .participants = part_geoms,
            .total_width = total_w,
            .total_height = total_h,
            .header_bottom_y = header_bottom,
            .footer_top_y = footer_top,
        };
    }

    pub fn deinit(self: *SequenceLayout, allocator: std.mem.Allocator) void {
        allocator.free(self.participants);
    }

    pub fn renderSvg(self: *const SequenceLayout, allocator: std.mem.Allocator) ![]u8 {
        var svg = svg_mod.SvgWriter.init(allocator);
        errdefer svg.deinit();
        try self.draw(.{ .allocator = allocator, .sink = &svg });
        return svg.toOwnedSlice();
    }

    /// Emit the same geometry to an SVG writer or another typed drawing sink.
    /// The sink must copy borrowed strings/points before each call returns.
    pub fn draw(self: *const SequenceLayout, input: anytype) !void {
        const allocator: std.mem.Allocator = input.allocator;
        const svg = input.sink;

        try svg.startSvg(self.total_width, self.total_height);
        try svg.writeStandardDefs();

        // Title
        if (self.diagram.title) |title| {
            try svg.entity(.{ .kind = .title });
            try svg.textSingleLine(
                self.total_width / 2.0,
                self.options.margin_y + 16.0,
                .middle,
                "zig-diagram-title",
                title,
            );
        }

        // Lifelines
        try svg.startGroup("zig-diagram-lifelines");
        for (self.participants) |p| {
            try svg.entity(.{ .kind = .lifeline, .name = self.diagram.participants.items[p.id].name });
            try svg.lineDotted(p.center_x, self.header_bottom_y, p.center_x, self.footer_top_y, "5,5", "zig-diagram-lifeline", null);
        }
        try svg.endGroup();

        // Paint activation bars behind messages and notes.
        try self.drawEvents(.{ .allocator = allocator, .sink = svg, .activations_only = true });
        try self.drawEvents(.{ .allocator = allocator, .sink = svg, .activations_only = false });

        // Top & Bottom Participant Header Boxes
        try svg.startGroup("zig-diagram-participants");
        for (self.participants) |p| {
            try svg.entity(.{ .kind = .participant, .name = self.diagram.participants.items[p.id].name });
            const h = p.box_height;
            const w = p.box_width;

            // Top Box
            const top_y = self.header_bottom_y - h;
            try svg.rect(p.center_x - w / 2.0, top_y, w, h, 4.0, 4.0, "zig-diagram-node-box");
            try svg.textSingleLine(p.center_x, top_y + h / 2.0 + 5.0, .middle, "zig-diagram-label", p.label);

            // Bottom Box
            const bot_y = self.footer_top_y;
            try svg.rect(p.center_x - w / 2.0, bot_y, w, h, 4.0, 4.0, "zig-diagram-node-box");
            try svg.textSingleLine(p.center_x, bot_y + h / 2.0 + 5.0, .middle, "zig-diagram-label", p.label);
        }
        try svg.endGroup();

        try svg.endSvg();
    }
    fn drawEvents(self: *const SequenceLayout, input: anytype) !void {
        const allocator: std.mem.Allocator = input.allocator;
        const svg = input.sink;
        const activations_only: bool = input.activations_only;
        // Activations & Messages & Notes
        var cur_y = self.header_bottom_y + 24.0;
        var msg_number: u32 = 1;

        // First pass: Collect activations
        var active_stacks = try allocator.alloc(std.ArrayList(f32), self.participants.len);
        defer {
            for (active_stacks) |*st| st.deinit(allocator);
            allocator.free(active_stacks);
        }
        for (active_stacks) |*st| {
            st.* = std.ArrayList(f32).empty;
        }

        try svg.startGroup(if (activations_only) "zig-diagram-activations" else "zig-diagram-messages");

        for (self.diagram.events.items, 0..) |ev, event_index| {
            try svg.entity(.{ .kind = .event, .index = @as(u32, @intCast(event_index)) });
            switch (ev) {
                .activate => |p_id| {
                    if (p_id < active_stacks.len) {
                        try active_stacks[p_id].append(allocator, cur_y);
                    }
                },
                .deactivate => |p_id| {
                    if (p_id < active_stacks.len and active_stacks[p_id].items.len > 0) {
                        const start_y = active_stacks[p_id].pop().?;
                        const p = self.participants[p_id];
                        const act_w = self.options.activation_width;
                        if (activations_only) try svg.rect(
                            p.center_x - act_w / 2.0,
                            start_y,
                            act_w,
                            cur_y - start_y,
                            2.0,
                            2.0,
                            "zig-diagram-activation",
                        );
                    }
                },
                .message => |m| {
                    const from_p = self.participants[m.from];
                    const to_p = self.participants[m.to];

                    const arrow_marker = switch (m.msg_type) {
                        .solid_arrow, .dotted_arrow => "arrow",
                        .solid_open, .dotted_open, .solid_async, .dotted_async => "arrow-open",
                        .solid_cross, .dotted_cross => "cross",
                    };

                    const is_dotted = (m.msg_type == .dotted_arrow or
                        m.msg_type == .dotted_open or
                        m.msg_type == .dotted_cross or
                        m.msg_type == .dotted_async);

                    const line_class = if (is_dotted) "zig-diagram-edge-line zig-diagram-edge-dotted" else "zig-diagram-edge-line";

                    if (m.from == m.to) {
                        // Self loop message
                        const loop_w: f32 = 36.0;
                        const loop_h: f32 = 24.0;
                        const start_x = from_p.center_x;
                        const self_line_class = if (is_dotted)
                            "zig-diagram-edge-line zig-diagram-self-arrow zig-diagram-edge-dotted"
                        else
                            "zig-diagram-edge-line zig-diagram-self-arrow";
                        const path_d = try std.fmt.allocPrint(
                            allocator,
                            "M {d:.1} {d:.1} L {d:.1} {d:.1} L {d:.1} {d:.1} L {d:.1} {d:.1}",
                            .{ start_x, cur_y, start_x + loop_w, cur_y, start_x + loop_w, cur_y + loop_h, start_x, cur_y + loop_h },
                        );
                        defer allocator.free(path_d);
                        if (!activations_only) try svg.path(path_d, self_line_class, arrow_marker);

                        if (m.text.len > 0) {
                            if (!activations_only) try svg.textSingleLine(
                                start_x + loop_w + 6.0,
                                cur_y + loop_h / 2.0 + 4.0,
                                .start,
                                "zig-diagram-label",
                                m.text,
                            );
                        }
                        cur_y += self.options.row_height + 16.0;
                    } else {
                        // Point-to-point message
                        const x1 = from_p.center_x;
                        const x2 = to_p.center_x;

                        if (is_dotted) {
                            if (!activations_only) try svg.lineDotted(x1, cur_y, x2, cur_y, "4,4", line_class, arrow_marker);
                        } else {
                            if (!activations_only) try svg.line(x1, cur_y, x2, cur_y, line_class, arrow_marker);
                        }

                        // Message text and optional autonumber
                        if (m.text.len > 0 or self.diagram.autonumber) {
                            const mid_x = (x1 + x2) / 2.0;
                            if (self.diagram.autonumber) {
                                const formatted_msg = try std.fmt.allocPrint(
                                    allocator,
                                    "[{d}] {s}",
                                    .{ msg_number, m.text },
                                );
                                defer allocator.free(formatted_msg);
                                if (!activations_only) try svg.textSingleLine(mid_x, cur_y - 8.0, .middle, "zig-diagram-label", formatted_msg);
                                msg_number += 1;
                            } else {
                                if (!activations_only) try svg.textSingleLine(mid_x, cur_y - 8.0, .middle, "zig-diagram-label", m.text);
                            }
                        }

                        cur_y += self.options.row_height;
                    }
                },
                .note => |n| {
                    const p1 = self.participants[n.first_participant];
                    var note_w: f32 = 140.0;
                    var note_x: f32 = p1.center_x - note_w / 2.0;

                    if (n.second_participant) |p2_id| {
                        const p2 = self.participants[p2_id];
                        const left_x = @min(p1.center_x, p2.center_x);
                        const right_x = @max(p1.center_x, p2.center_x);
                        note_x = left_x - 10.0;
                        note_w = (right_x - left_x) + 20.0;
                    } else {
                        switch (n.placement) {
                            .over => note_x = p1.center_x - note_w / 2.0,
                            .left_of => note_x = p1.center_x - note_w - 12.0,
                            .right_of => note_x = p1.center_x + 12.0,
                        }
                    }

                    const note_h: f32 = 32.0;
                    if (!activations_only) try svg.rect(note_x, cur_y - 12.0, note_w, note_h, 3.0, 3.0, "zig-diagram-note-box");
                    if (!activations_only) try svg.textSingleLine(note_x + note_w / 2.0, cur_y + 8.0, .middle, "zig-diagram-note-text", n.text);

                    cur_y += self.options.row_height;
                },
            }
        }

        // Close any dangling activations that were not explicitly deactivated
        for (active_stacks, 0..) |st, p_id| {
            for (st.items, 0..) |start_y, depth| {
                try svg.entity(.{ .kind = .activation, .name = self.diagram.participants.items[p_id].name, .index = @as(u32, @intCast(depth)) });
                const p = self.participants[p_id];
                const act_w = self.options.activation_width;
                if (activations_only) try svg.rect(
                    p.center_x - act_w / 2.0,
                    start_y,
                    act_w,
                    cur_y - start_y,
                    2.0,
                    2.0,
                    "zig-diagram-activation",
                );
            }
        }

        try svg.endGroup();
    }
};

test "sequence layout solves positions and produces valid svg" {
    const src =
        \\sequenceDiagram
        \\  autonumber
        \\  title Order Flow
        \\  participant Client
        \\  participant Server
        \\  Client->>+Server: POST /order
        \\  Note over Server: Validate stock
        \\  Server-->>-Client: 200 OK
    ;

    var diag = try parser.parse(std.testing.allocator, src);
    defer diag.deinit(std.testing.allocator);

    var layout = try SequenceLayout.solve(std.testing.allocator, &diag, .{});
    defer layout.deinit(std.testing.allocator);

    try std.testing.expect(layout.total_width > 200.0);
    try std.testing.expect(layout.total_height > 150.0);
    try std.testing.expectEqual(@as(usize, 2), layout.participants.len);

    const svg_out = try layout.renderSvg(std.testing.allocator);
    defer std.testing.allocator.free(svg_out);

    try std.testing.expect(std.mem.indexOf(u8, svg_out, "<svg") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Order Flow") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "POST /order") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "zig-diagram-lifeline") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "zig-diagram-activation") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "</svg>") != null);
}

test "sequence layout handles self loops and multi-participant notes" {
    const src =
        \\sequenceDiagram
        \\  participant A as Alice
        \\  participant B as Bob
        \\  A->>A: Self processing
        \\  Note left of A: Local state
        \\  Note right of B: Remote state
        \\  Note over A,B: Shared state
        \\  A-xBob: Async fail
        \\  B--)A: Dotted open
    ;

    var diag = try parser.parse(std.testing.allocator, src);
    defer diag.deinit(std.testing.allocator);

    var layout = try SequenceLayout.solve(std.testing.allocator, &diag, .{});
    defer layout.deinit(std.testing.allocator);

    const svg_out = try layout.renderSvg(std.testing.allocator);
    defer std.testing.allocator.free(svg_out);

    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Self processing") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Local state") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Remote state") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Shared state") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "Async fail") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_out, "zig-diagram-self-arrow") != null);
}
