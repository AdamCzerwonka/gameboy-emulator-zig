const std = @import("std");
const Bus = @import("bus.zig");
const TestFixture = @import("test_util.zig").TestFixture;

const Cpu = @This();

a: u8,
b: u8,
c: u8,
d: u8,
e: u8,
h: u8,
l: u8,

pc: u16,
sp: u16,

f: packed struct(u8) {
    _: u4 = 0,
    c: bool,
    h: bool,
    n: bool,
    z: bool,
},

pub fn init() Cpu {
    return .{ .a = 0x01, .b = 0x00, .c = 0x13, .d = 0x00, .e = 0xD8, .h = 0x01, .l = 0x4d, .pc = 0x0100, .sp = 0xFFFE, .f = .{
        .c = true,
        .h = true,
        .n = false,
        .z = true,
    } };
}

pub fn step(self: *Cpu, bus: *Bus) u8 {
    const opcode = self.fetch8(bus);

    switch (opcode) {
        0x00 => return 4, // NOP
        else => std.debug.panic("Unknown opcode: {x}; pc: {x}", .{ opcode, self.pc - 1 }),
    }
}

fn fetch8(self: *Cpu, bus: *Bus) u8 {
    const value = bus.read(self.pc);
    self.pc +%= 1;
    return value;
}

fn fetch16(self: *Cpu, bus: *Bus) u16 {
    const low = bus.read(self.pc);
    self.pc +%= 1;
    const high = bus.read(self.pc);
    self.pc +%= 1;
    return (@as(u16, high) << 8) | @as(u16, low);
}

pub fn getAF(self: *const Cpu) u16 {
    const f_value: u8 = @bitCast(self.f);
    return (@as(u16, self.a) << 8) | @as(u16, f_value);
}

pub fn setAF(self: *Cpu, value: u16) void {
    self.a = @truncate(value >> 8);
    const f_value: u8 = @truncate(value);
    self.f.z = (f_value & 0x80) != 0;
    self.f.n = (f_value & 0x40) != 0;
    self.f.h = (f_value & 0x20) != 0;
    self.f.c = (f_value & 0x10) != 0;
}

pub fn getBC(self: *const Cpu) u16 {
    return (@as(u16, self.b) << 8) | @as(u16, self.c);
}

pub fn setBC(self: *Cpu, value: u16) void {
    self.b = @truncate(value >> 8);
    self.c = @truncate(value);
}

pub fn getDE(self: *const Cpu) u16 {
    return (@as(u16, self.d) << 8) | @as(u16, self.e);
}

pub fn setDE(self: *Cpu, value: u16) void {
    self.d = @truncate(value >> 8);
    self.e = @truncate(value);
}

pub fn getHL(self: *const Cpu) u16 {
    return (@as(u16, self.h) << 8) | @as(u16, self.l);
}

pub fn setHL(self: *Cpu, value: u16) void {
    self.h = @truncate(value >> 8);
    self.l = @truncate(value);
}

test "Step NOP" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x00; // NOP
    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.pc);
    try std.testing.expectEqual(@as(u8, 4), cycles);
}

test "Fetch 8-bit value" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x42;
    try std.testing.expectEqual(@as(u8, 0x42), cpu.fetch8(bus));
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.pc);
}

test "Fetch 8-bit wraparound" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.pc = 0xFFFF;
    bus.write(0xFFFF, 0x42);
    try std.testing.expectEqual(@as(u8, 0x42), cpu.fetch8(bus));
    try std.testing.expectEqual(@as(u16, 0x0000), cpu.pc);
}

test "Fetch 16-bit value" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    fixture.rom[0x0100] = 0x34;
    fixture.rom[0x0101] = 0x12;

    try std.testing.expectEqual(@as(u16, 0x1234), cpu.fetch16(bus));
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.pc);
}

test "Fetch 16-bit wraparound" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.pc = 0xFFFF;
    bus.write(0xFFFF, 0x34);
    fixture.rom[0x0000] = 0x12;

    try std.testing.expectEqual(@as(u16, 0x1234), cpu.fetch16(bus));
    try std.testing.expectEqual(@as(u16, 0x0001), cpu.pc);
}

test "Z flag read" {
    var cpu = Cpu.init();
    cpu.setAF(0x0080);
    try std.testing.expectEqual(true, cpu.f.z);
    try std.testing.expectEqual(false, cpu.f.n);
    try std.testing.expectEqual(false, cpu.f.h);
    try std.testing.expectEqual(false, cpu.f.c);
}

test "N flag read" {
    var cpu = Cpu.init();
    cpu.setAF(0x0040);
    try std.testing.expectEqual(true, cpu.f.n);
    try std.testing.expectEqual(false, cpu.f.z);
    try std.testing.expectEqual(false, cpu.f.h);
    try std.testing.expectEqual(false, cpu.f.c);
}

test "H flag read" {
    var cpu = Cpu.init();
    cpu.setAF(0x0020);
    try std.testing.expectEqual(true, cpu.f.h);
    try std.testing.expectEqual(false, cpu.f.z);
    try std.testing.expectEqual(false, cpu.f.n);
    try std.testing.expectEqual(false, cpu.f.c);
}

test "C flag read" {
    var cpu = Cpu.init();
    cpu.setAF(0x0010);
    try std.testing.expectEqual(true, cpu.f.c);
    try std.testing.expectEqual(false, cpu.f.z);
    try std.testing.expectEqual(false, cpu.f.n);
    try std.testing.expectEqual(false, cpu.f.h);
}

test "Init CPU state" {
    const cpu = Cpu.init();
    try std.testing.expectEqual(0x01B0, cpu.getAF());
    try std.testing.expectEqual(0x0013, cpu.getBC());
    try std.testing.expectEqual(0x00D8, cpu.getDE());
    try std.testing.expectEqual(0x014d, cpu.getHL());
    try std.testing.expectEqual(0x0100, cpu.pc);
    try std.testing.expectEqual(0xFFFE, cpu.sp);
}

test "Set/Get AF" {
    var cpu = Cpu.init();
    cpu.setAF(0x12FF);
    try std.testing.expectEqual(0x12F0, cpu.getAF());
    try std.testing.expectEqual(0x12, cpu.a);
    try std.testing.expectEqual(true, cpu.f.z);
    try std.testing.expectEqual(true, cpu.f.n);
    try std.testing.expectEqual(true, cpu.f.h);
    try std.testing.expectEqual(true, cpu.f.c);
}

test "Set/Get BC" {
    var cpu = Cpu.init();
    cpu.setBC(0x1234);
    try std.testing.expectEqual(0x1234, cpu.getBC());
    try std.testing.expectEqual(0x12, cpu.b);
    try std.testing.expectEqual(0x34, cpu.c);
}

test "Set/Get DE" {
    var cpu = Cpu.init();
    cpu.setDE(0x1234);
    try std.testing.expectEqual(0x1234, cpu.getDE());
    try std.testing.expectEqual(0x12, cpu.d);
    try std.testing.expectEqual(0x34, cpu.e);
}

test "Set/Get HL" {
    var cpu = Cpu.init();
    cpu.setHL(0x1234);
    try std.testing.expectEqual(0x1234, cpu.getHL());
    try std.testing.expectEqual(0x12, cpu.h);
    try std.testing.expectEqual(0x34, cpu.l);
}
