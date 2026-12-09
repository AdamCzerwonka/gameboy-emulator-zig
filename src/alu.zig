const std = @import("std");
const Flags = @import("registers.zig").Flags;

/// Performs the ALU operation selected by `op` on `a` and `value`, updating
/// `f` and returning the new value of A (unchanged for CP).
pub fn alu(f: *Flags, op: u3, a: u8, value: u8) u8 {
    const c_value = @as(u8, @intFromBool(f.c));
    var result: u8 = 0;
    switch (op) {
        0 => { // ADD A, value
            result = a +% value;
            f.z = (result == 0);
            f.n = false;
            f.h = (a & 0xF) + (value & 0xF) > 0xF;
            f.c = @as(u16, a) + @as(u16, value) > 0xFF;
        },
        1 => { // ADC A, value
            result = a +% value +% c_value;
            f.z = (result == 0);
            f.n = false;
            f.h = (a & 0xF) + (value & 0xF) + c_value > 0xF;
            f.c = @as(u16, a) + @as(u16, value) + @as(u16, c_value) > 0xFF;
        },
        2 => { // SUB A, value
            result = a -% value;
            f.z = (result == 0);
            f.n = true;
            f.h = (a & 0xF) < (value & 0xF);
            f.c = a < value;
        },
        3 => { // SBC A, value
            result = a -% value -% c_value;
            f.z = (result == 0);
            f.n = true;
            f.h = (a & 0xF) < (value & 0xF) + c_value;
            f.c = @as(u16, a) < @as(u16, value) + @as(u16, c_value);
        },
        4 => { // AND A, value
            result = a & value;
            f.z = (result == 0);
            f.n = false;
            f.h = true;
            f.c = false;
        },
        5 => { // XOR A, value
            result = a ^ value;
            f.z = (result == 0);
            f.n = false;
            f.h = false;
            f.c = false;
        },
        6 => { // OR A, value
            result = a | value;
            f.z = (result == 0);
            f.n = false;
            f.h = false;
            f.c = false;
        },
        7 => { // CP A, value
            result = a -% value;
            f.z = (result == 0);
            f.n = true;
            f.h = (a & 0xF) < (value & 0xF);
            f.c = a < value;
            return a; // CP discards the result
        },
    }
    return result;
}

pub fn inc8(f: *Flags, value: u8) u8 {
    const result = value +% 1;

    f.n = false;
    f.z = (result == 0);
    f.h = ((value & 0xF) == 0xF);

    return result;
}

pub fn dec8(f: *Flags, value: u8) u8 {
    const result = value -% 1;

    f.n = true;
    f.z = (result == 0);
    f.h = ((value & 0xF) == 0x0);

    return result;
}

const Case = struct {
    a: u8,
    value: u8,
    expected_result: u8,
    expected_z: bool,
    expected_n: bool,
    expected_h: bool,
    expected_c: bool,
};

fn runCases(op: u3, carry_in: bool, cases: []const Case) !void {
    for (cases, 0..) |c, i| {
        errdefer std.debug.print("failed case {d}\n", .{i});
        var f: Flags = .{ .c = carry_in, .h = false, .n = false, .z = false };
        const result = alu(&f, op, c.a, c.value);
        try std.testing.expectEqual(c.expected_result, result);
        try std.testing.expectEqual(c.expected_z, f.z);
        try std.testing.expectEqual(c.expected_n, f.n);
        try std.testing.expectEqual(c.expected_h, f.h);
        try std.testing.expectEqual(c.expected_c, f.c);
    }
}

test "ALU ADD sets flags correctly" {
    try runCases(0, false, &.{
        .{ .a = 0x3A, .value = 0xC6, .expected_result = 0x00, .expected_z = true, .expected_n = false, .expected_h = true, .expected_c = true },
        .{ .a = 0x0F, .value = 0x01, .expected_result = 0x10, .expected_z = false, .expected_n = false, .expected_h = true, .expected_c = false },
        .{ .a = 0xFF, .value = 0x01, .expected_result = 0x00, .expected_z = true, .expected_n = false, .expected_h = true, .expected_c = true },
        .{ .a = 0x01, .value = 0x01, .expected_result = 0x02, .expected_z = false, .expected_n = false, .expected_h = false, .expected_c = false },
    });
}

test "ALU ADC set flags correctly" {
    try runCases(1, true, &.{
        .{ .a = 0x3A, .value = 0xC6, .expected_result = 0x01, .expected_z = false, .expected_n = false, .expected_h = true, .expected_c = true },
        .{ .a = 0x0F, .value = 0x01, .expected_result = 0x11, .expected_z = false, .expected_n = false, .expected_h = true, .expected_c = false },
        .{ .a = 0xFF, .value = 0x01, .expected_result = 0x01, .expected_z = false, .expected_n = false, .expected_h = true, .expected_c = true },
        .{ .a = 0x01, .value = 0x01, .expected_result = 0x03, .expected_z = false, .expected_n = false, .expected_h = false, .expected_c = false },
        .{ .a = 0xFF, .value = 0x00, .expected_result = 0x00, .expected_z = true, .expected_n = false, .expected_h = true, .expected_c = true },
    });
}

test "ALU SUB set flags correctly" {
    try runCases(2, false, &.{
        .{ .a = 0x3E, .value = 0x3E, .expected_result = 0x00, .expected_z = true, .expected_n = true, .expected_h = false, .expected_c = false },
        .{ .a = 0x3E, .value = 0x0F, .expected_result = 0x2F, .expected_z = false, .expected_n = true, .expected_h = true, .expected_c = false },
        .{ .a = 0x00, .value = 0x01, .expected_result = 0xFF, .expected_z = false, .expected_n = true, .expected_h = true, .expected_c = true },
        .{ .a = 0x10, .value = 0x01, .expected_result = 0x0F, .expected_z = false, .expected_n = true, .expected_h = true, .expected_c = false },
    });
}

test "ALU SBC set flags correctly" {
    try runCases(3, true, &.{
        .{ .a = 0x00, .value = 0x00, .expected_result = 0xFF, .expected_z = false, .expected_n = true, .expected_h = true, .expected_c = true },
        .{ .a = 0x10, .value = 0x0F, .expected_result = 0x00, .expected_z = true, .expected_n = true, .expected_h = true, .expected_c = false },
    });
}

test "ALU AND set flags correctly" {
    try runCases(4, false, &.{
        .{ .a = 0x3E, .value = 0x3E, .expected_result = 0x3E, .expected_z = false, .expected_n = false, .expected_h = true, .expected_c = false },
        .{ .a = 0x3E, .value = 0x0F, .expected_result = 0x0E, .expected_z = false, .expected_n = false, .expected_h = true, .expected_c = false },
        .{ .a = 0x00, .value = 0x01, .expected_result = 0x00, .expected_z = true, .expected_n = false, .expected_h = true, .expected_c = false },
        .{ .a = 0x10, .value = 0x01, .expected_result = 0x00, .expected_z = true, .expected_n = false, .expected_h = true, .expected_c = false },
    });
}

test "ALU XOR set flags correctly" {
    try runCases(5, false, &.{
        .{ .a = 0x3E, .value = 0x3E, .expected_result = 0x00, .expected_z = true, .expected_n = false, .expected_h = false, .expected_c = false },
        .{ .a = 0x3E, .value = 0x0F, .expected_result = 0x31, .expected_z = false, .expected_n = false, .expected_h = false, .expected_c = false },
        .{ .a = 0x00, .value = 0x01, .expected_result = 0x01, .expected_z = false, .expected_n = false, .expected_h = false, .expected_c = false },
        .{ .a = 0x10, .value = 0x01, .expected_result = 0x11, .expected_z = false, .expected_n = false, .expected_h = false, .expected_c = false },
    });
}

test "ALU OR set flags correctly" {
    try runCases(6, false, &.{
        .{ .a = 0x3E, .value = 0x3E, .expected_result = 0x3E, .expected_z = false, .expected_n = false, .expected_h = false, .expected_c = false },
        .{ .a = 0x3E, .value = 0x0F, .expected_result = 0x3F, .expected_z = false, .expected_n = false, .expected_h = false, .expected_c = false },
        .{ .a = 0x00, .value = 0x01, .expected_result = 0x01, .expected_z = false, .expected_n = false, .expected_h = false, .expected_c = false },
        .{ .a = 0x10, .value = 0x01, .expected_result = 0x11, .expected_z = false, .expected_n = false, .expected_h = false, .expected_c = false },
        .{ .a = 0x00, .value = 0x00, .expected_result = 0x00, .expected_z = true, .expected_n = false, .expected_h = false, .expected_c = false },
    });
}

test "ALU CP set flags correctly" {
    try runCases(7, false, &.{
        .{ .a = 0x3E, .value = 0x3E, .expected_result = 0x3E, .expected_z = true, .expected_n = true, .expected_h = false, .expected_c = false },
        .{ .a = 0x3E, .value = 0x0F, .expected_result = 0x3E, .expected_z = false, .expected_n = true, .expected_h = true, .expected_c = false },
        .{ .a = 0x00, .value = 0x01, .expected_result = 0x00, .expected_z = false, .expected_n = true, .expected_h = true, .expected_c = true },
        .{ .a = 0x10, .value = 0x01, .expected_result = 0x10, .expected_z = false, .expected_n = true, .expected_h = true, .expected_c = false },
    });
}

test "8bit decrement correctly sets flags" {
    var f: Flags = .{ .c = true, .h = true, .n = true, .z = true };

    // Test decrementing 0x02 to 0x01
    const result = dec8(&f, 0x02);
    try std.testing.expectEqual(@as(u8, 0x01), result);
    try std.testing.expectEqual(false, f.z);
    try std.testing.expectEqual(true, f.n);
    try std.testing.expectEqual(false, f.h);
    try std.testing.expectEqual(true, f.c);

    // Test decrementing 0x01 to 0x00
    const result2 = dec8(&f, 0x01);
    try std.testing.expectEqual(@as(u8, 0x00), result2);
    try std.testing.expectEqual(true, f.z);
    try std.testing.expectEqual(true, f.n);
    try std.testing.expectEqual(false, f.h);
    try std.testing.expectEqual(true, f.c);

    // Test decrementing 0x00 to 0xFF
    const result3 = dec8(&f, 0x00);
    try std.testing.expectEqual(@as(u8, 0xFF), result3);
    try std.testing.expectEqual(false, f.z);
    try std.testing.expectEqual(true, f.n);
    try std.testing.expectEqual(true, f.h);
    try std.testing.expectEqual(true, f.c);

    // Test decrementing 0x10 to 0x0F
    const result4 = dec8(&f, 0x10);
    try std.testing.expectEqual(@as(u8, 0x0F), result4);
    try std.testing.expectEqual(false, f.z);
    try std.testing.expectEqual(true, f.n);
    try std.testing.expectEqual(true, f.h);
    try std.testing.expectEqual(true, f.c);

    // Test if C is preserved
    f = .{ .c = false, .h = true, .n = true, .z = true };
    const result5 = dec8(&f, 0x02);
    try std.testing.expectEqual(@as(u8, 0x01), result5);
    try std.testing.expectEqual(false, f.z);
    try std.testing.expectEqual(true, f.n);
    try std.testing.expectEqual(false, f.h);
    try std.testing.expectEqual(false, f.c);
}

test "8bit increment correctly sets flags" {
    var f: Flags = .{ .c = true, .h = true, .n = true, .z = true };

    // Test incrementing 0x00 to 0x01
    const result = inc8(&f, 0x00);
    try std.testing.expectEqual(@as(u8, 0x01), result);
    try std.testing.expectEqual(false, f.z);
    try std.testing.expectEqual(false, f.n);
    try std.testing.expectEqual(false, f.h);
    try std.testing.expectEqual(true, f.c);

    // Test incrementing 0xFF to 0x00
    const result2 = inc8(&f, 0xFF);
    try std.testing.expectEqual(@as(u8, 0x00), result2);
    try std.testing.expectEqual(true, f.z);
    try std.testing.expectEqual(false, f.n);
    try std.testing.expectEqual(true, f.h);
    try std.testing.expectEqual(true, f.c);

    // Test incrementing 0x0F to 0x10
    const result3 = inc8(&f, 0x0F);
    try std.testing.expectEqual(@as(u8, 0x10), result3);
    try std.testing.expectEqual(false, f.z);
    try std.testing.expectEqual(false, f.n);
    try std.testing.expectEqual(true, f.h);
    try std.testing.expectEqual(true, f.c);

    // Test if C is preserved
    f = .{ .c = false, .h = true, .n = true, .z = true };
    const result4 = inc8(&f, 0x00);
    try std.testing.expectEqual(@as(u8, 0x01), result4);
    try std.testing.expectEqual(false, f.z);
    try std.testing.expectEqual(false, f.n);
    try std.testing.expectEqual(false, f.h);
    try std.testing.expectEqual(false, f.c);
}
