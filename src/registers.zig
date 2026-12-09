const std = @import("std");

const Registers = @This();

pub const Flags = packed struct(u8) {
    _: u4 = 0,
    c: bool,
    h: bool,
    n: bool,
    z: bool,
};

a: u8,
b: u8,
c: u8,
d: u8,
e: u8,
h: u8,
l: u8,

pc: u16,
sp: u16,

f: Flags,

/// Register state after the DMG boot ROM has finished.
pub fn init() Registers {
    return .{ .a = 0x01, .b = 0x00, .c = 0x13, .d = 0x00, .e = 0xD8, .h = 0x01, .l = 0x4d, .pc = 0x0100, .sp = 0xFFFE, .f = .{
        .c = true,
        .h = true,
        .n = false,
        .z = true,
    } };
}

pub fn getAF(self: *const Registers) u16 {
    const f_value: u8 = @bitCast(self.f);
    return (@as(u16, self.a) << 8) | @as(u16, f_value);
}

pub fn setAF(self: *Registers, value: u16) void {
    self.a = @truncate(value >> 8);
    const f_value: u8 = @truncate(value);
    self.f.z = (f_value & 0x80) != 0;
    self.f.n = (f_value & 0x40) != 0;
    self.f.h = (f_value & 0x20) != 0;
    self.f.c = (f_value & 0x10) != 0;
}

pub fn getBC(self: *const Registers) u16 {
    return (@as(u16, self.b) << 8) | @as(u16, self.c);
}

pub fn setBC(self: *Registers, value: u16) void {
    self.b = @truncate(value >> 8);
    self.c = @truncate(value);
}

pub fn getDE(self: *const Registers) u16 {
    return (@as(u16, self.d) << 8) | @as(u16, self.e);
}

pub fn setDE(self: *Registers, value: u16) void {
    self.d = @truncate(value >> 8);
    self.e = @truncate(value);
}

pub fn getHL(self: *const Registers) u16 {
    return (@as(u16, self.h) << 8) | @as(u16, self.l);
}

pub fn setHL(self: *Registers, value: u16) void {
    self.h = @truncate(value >> 8);
    self.l = @truncate(value);
}

test "Z flag read" {
    var regs = Registers.init();
    regs.setAF(0x0080);
    try std.testing.expectEqual(true, regs.f.z);
    try std.testing.expectEqual(false, regs.f.n);
    try std.testing.expectEqual(false, regs.f.h);
    try std.testing.expectEqual(false, regs.f.c);
}

test "N flag read" {
    var regs = Registers.init();
    regs.setAF(0x0040);
    try std.testing.expectEqual(true, regs.f.n);
    try std.testing.expectEqual(false, regs.f.z);
    try std.testing.expectEqual(false, regs.f.h);
    try std.testing.expectEqual(false, regs.f.c);
}

test "H flag read" {
    var regs = Registers.init();
    regs.setAF(0x0020);
    try std.testing.expectEqual(true, regs.f.h);
    try std.testing.expectEqual(false, regs.f.z);
    try std.testing.expectEqual(false, regs.f.n);
    try std.testing.expectEqual(false, regs.f.c);
}

test "C flag read" {
    var regs = Registers.init();
    regs.setAF(0x0010);
    try std.testing.expectEqual(true, regs.f.c);
    try std.testing.expectEqual(false, regs.f.z);
    try std.testing.expectEqual(false, regs.f.n);
    try std.testing.expectEqual(false, regs.f.h);
}

test "Init CPU state" {
    const regs = Registers.init();
    try std.testing.expectEqual(0x01B0, regs.getAF());
    try std.testing.expectEqual(0x0013, regs.getBC());
    try std.testing.expectEqual(0x00D8, regs.getDE());
    try std.testing.expectEqual(0x014d, regs.getHL());
    try std.testing.expectEqual(0x0100, regs.pc);
    try std.testing.expectEqual(0xFFFE, regs.sp);
}

test "Set/Get AF" {
    var regs = Registers.init();
    regs.setAF(0x12FF);
    try std.testing.expectEqual(0x12F0, regs.getAF());
    try std.testing.expectEqual(0x12, regs.a);
    try std.testing.expectEqual(true, regs.f.z);
    try std.testing.expectEqual(true, regs.f.n);
    try std.testing.expectEqual(true, regs.f.h);
    try std.testing.expectEqual(true, regs.f.c);
}

test "Set/Get BC" {
    var regs = Registers.init();
    regs.setBC(0x1234);
    try std.testing.expectEqual(0x1234, regs.getBC());
    try std.testing.expectEqual(0x12, regs.b);
    try std.testing.expectEqual(0x34, regs.c);
}

test "Set/Get DE" {
    var regs = Registers.init();
    regs.setDE(0x1234);
    try std.testing.expectEqual(0x1234, regs.getDE());
    try std.testing.expectEqual(0x12, regs.d);
    try std.testing.expectEqual(0x34, regs.e);
}

test "Set/Get HL" {
    var regs = Registers.init();
    regs.setHL(0x1234);
    try std.testing.expectEqual(0x1234, regs.getHL());
    try std.testing.expectEqual(0x12, regs.h);
    try std.testing.expectEqual(0x34, regs.l);
}
