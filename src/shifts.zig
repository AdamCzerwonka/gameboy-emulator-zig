const std = @import("std");
const Flags = @import("registers.zig").Flags;

pub fn rotateShift(f: *Flags, op: u3, value: u8) u8 {
    const old_carry = f.c;

    var carry_out: bool = false;
    var new_value: u8 = 0;

    switch (op) {
        0 => { // RLC
            new_value = (value << 1) | (value >> 7);
            carry_out = (value & 0x80) != 0;
        },
        1 => { // RRC
            new_value = (value >> 1) | (value << 7);
            carry_out = (value & 0x01) != 0;
        },
        2 => { // RL
            new_value = (value << 1) | @as(u8, @intFromBool(old_carry));
            carry_out = (value & 0x80) != 0;
        },
        3 => { // RR
            new_value = (value >> 1) | (@as(u8, @intFromBool(old_carry)) << 7);
            carry_out = (value & 0x01) != 0;
        },
        4 => { // SLA
            new_value = value << 1;
            carry_out = (value & 0x80) != 0;
        },
        5 => { // SRA
            new_value = (value >> 1) | (value & 0x80);
            carry_out = (value & 0x01) != 0;
        },
        6 => { // SWAP
            new_value = ((value & 0x0F) << 4) | ((value & 0xF0) >> 4);
            carry_out = false;
        },
        7 => { // SRL
            new_value = value >> 1;
            carry_out = (value & 0x01) != 0;
        },
    }

    f.c = carry_out;
    f.z = new_value == 0;
    f.n = false;
    f.h = false;

    return new_value;
}

const Case = struct {
    input: u8,
    expected_output: u8,
    expected_flags: Flags,
    carry_in: bool = false,
};

fn runTestCases(cases: []const Case, op: u3) !void {
    for (cases, 0..) |c, i| {
        var f: Flags = .{
            .z = false,
            .n = false,
            .h = false,
            .c = c.carry_in,
        };
        const result = rotateShift(&f, op, c.input);
        errdefer std.debug.print("failed case {d}\n", .{i});
        try std.testing.expectEqual(c.expected_output, result);
        try std.testing.expectEqual(c.expected_flags.z, f.z);
        try std.testing.expectEqual(c.expected_flags.n, f.n);
        try std.testing.expectEqual(c.expected_flags.h, f.h);
        try std.testing.expectEqual(c.expected_flags.c, f.c);
    }
}

test "rotateShift() RLC" {
    const cases = [_]Case{
        .{ .input = 0x85, .expected_output = 0x0B, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = true } },
        .{ .input = 0x80, .expected_output = 0x1, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = true } },
        .{ .input = 0x0, .expected_output = 0x0, .expected_flags = Flags{ .z = true, .n = false, .h = false, .c = false } },
    };
    try runTestCases(cases[0..], 0);
}

test "rotateShift() RRC" {
    const cases = [_]Case{
        .{ .input = 0x85, .expected_output = 0xC2, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = true } },
        .{ .input = 0x1, .expected_output = 0x80, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = true } },
        .{ .input = 0x0, .expected_output = 0x0, .expected_flags = Flags{ .z = true, .n = false, .h = false, .c = false } },
    };
    try runTestCases(cases[0..], 1);
}

test "rotateShift() RL" {
    const cases = [_]Case{
        .{ .input = 0x85, .expected_output = 0x0A, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = true }, .carry_in = false },
        .{ .input = 0x80, .expected_output = 0x1, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = true }, .carry_in = true },
        .{ .input = 0x0, .expected_output = 0x1, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = false }, .carry_in = true },
        .{ .input = 0x0, .expected_output = 0x0, .expected_flags = Flags{ .z = true, .n = false, .h = false, .c = false }, .carry_in = false },
    };
    try runTestCases(cases[0..], 2);
}

test "rotateShift() RR" {
    const cases = [_]Case{
        .{ .input = 0x85, .expected_output = 0x42, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = true }, .carry_in = false },
        .{ .input = 0x1, .expected_output = 0x80, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = true }, .carry_in = true },
        .{ .input = 0x0, .expected_output = 0x80, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = false }, .carry_in = true },
        .{ .input = 0x0, .expected_output = 0x0, .expected_flags = Flags{ .z = true, .n = false, .h = false, .c = false }, .carry_in = false },
    };
    try runTestCases(cases[0..], 3);
}

test "rotateShift() SLA" {
    const cases = [_]Case{
        .{ .input = 0x85, .expected_output = 0x0A, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = true } },
        .{ .input = 0x80, .expected_output = 0x0, .expected_flags = Flags{ .z = true, .n = false, .h = false, .c = true } },
        .{ .input = 0x0, .expected_output = 0x0, .expected_flags = Flags{ .z = true, .n = false, .h = false, .c = false } },
    };
    try runTestCases(cases[0..], 4);
}

test "rotateShift() SRA" {
    const cases = [_]Case{
        .{ .input = 0x85, .expected_output = 0xC2, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = true } },
        .{ .input = 0x1, .expected_output = 0x0, .expected_flags = Flags{ .z = true, .n = false, .h = false, .c = true } },
        .{ .input = 0x80, .expected_output = 0xC0, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = false } },
        .{ .input = 0x0, .expected_output = 0x0, .expected_flags = Flags{ .z = true, .n = false, .h = false, .c = false } },
    };
    try runTestCases(cases[0..], 5);
}

test "rotateShift() SWAP" {
    const cases = [_]Case{
        .{ .input = 0x85, .expected_output = 0x58, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = false } },
        .{ .input = 0x0, .expected_output = 0x0, .expected_flags = Flags{ .z = true, .n = false, .h = false, .c = false } },
    };
    try runTestCases(cases[0..], 6);
}

test "rotateShift() SRL" {
    const cases = [_]Case{
        .{ .input = 0x85, .expected_output = 0x42, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = true } },
        .{ .input = 0x1, .expected_output = 0x0, .expected_flags = Flags{ .z = true, .n = false, .h = false, .c = true } },
        .{ .input = 0x80, .expected_output = 0x40, .expected_flags = Flags{ .z = false, .n = false, .h = false, .c = false } },
        .{ .input = 0x0, .expected_output = 0x0, .expected_flags = Flags{ .z = true, .n = false, .h = false, .c = false } },
    };
    try runTestCases(cases[0..], 7);
}
