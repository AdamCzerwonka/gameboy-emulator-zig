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
        0xC3 => { // JP nn
            self.pc = self.fetch16(bus);
            return 16;
        },
        0x76 => { // HALT
            // TODO: Implement HALT instruction
            return 4;
        },
        0x40...0x75, 0x77...0x7F => { // LD r1, r2
            const r1_index: u3 = @truncate(opcode >> 3);
            const r2_index: u3 = @truncate(opcode);

            const value = self.getReg8(bus, r2_index);
            self.setReg8(bus, r1_index, value);

            if (r1_index == 6 or r2_index == 6) {
                return 8;
            } else {
                return 4;
            }
        },
        0x06, 0x16, 0x26, 0x36, 0x0E, 0x1E, 0x2E, 0x3E => { // LD r, n
            const r_index: u3 = @truncate(opcode >> 3);
            const value = self.fetch8(bus);
            self.setReg8(bus, r_index, value);
            if (r_index == 6) {
                return 12;
            } else {
                return 8;
            }
        },
        0x04, 0x0C, 0x14, 0x1C, 0x24, 0x2C, 0x34, 0x3C => { // INC r
            const r_index: u3 = @truncate(opcode >> 3);
            const old = self.getReg8(bus, r_index);
            const result = inc8(self, old);
            self.setReg8(bus, r_index, result);

            // cycles
            if (r_index == 6) {
                return 12;
            } else {
                return 4;
            }
        },
        0x05, 0x0D, 0x15, 0x1D, 0x25, 0x2D, 0x35, 0x3D => { // DEC r
            const r_index: u3 = @truncate(opcode >> 3);
            const old = self.getReg8(bus, r_index);
            const result = dec8(self, old);
            self.setReg8(bus, r_index, result);

            // cycles
            if (r_index == 6) {
                return 12;
            } else {
                return 4;
            }
        },
        else => std.debug.panic("Unknown opcode: {x}; pc: {x}", .{ opcode, self.pc -% 1 }),
    }
}

fn inc8(self: *Cpu, value: u8) u8 {
    const result = value +% 1;

    // flags
    self.f.n = false;
    self.f.z = (result == 0);
    self.f.h = ((value & 0xF) == 0xF);

    return result;
}

fn dec8(self: *Cpu, value: u8) u8 {
    const result = value -% 1;

    // flags
    self.f.n = true;
    self.f.z = (result == 0);
    self.f.h = ((value & 0xF) == 0x0);

    return result;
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

fn getReg8(self: *const Cpu, bus: *Bus, index: u3) u8 {
    return switch (index) {
        0 => self.b,
        1 => self.c,
        2 => self.d,
        3 => self.e,
        4 => self.h,
        5 => self.l,
        6 => {
            const addr = self.getHL();
            return bus.read(addr);
        },
        7 => self.a,
    };
}

fn setReg8(self: *Cpu, bus: *Bus, index: u3, value: u8) void {
    switch (index) {
        0 => self.b = value,
        1 => self.c = value,
        2 => self.d = value,
        3 => self.e = value,
        4 => self.h = value,
        5 => self.l = value,
        6 => {
            const addr = self.getHL();
            bus.write(addr, value);
        },
        7 => self.a = value,
    }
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

test "Step INC r works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x04; // INC B
    cpu.b = 0x12;
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x13), cpu.b);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.pc);
}

test "Step INC (HL) works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x34; // INC (HL)
    cpu.setHL(0xCDEF);
    bus.write(0xCDEF, 0x12);
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x13), bus.read(0xCDEF));
    try std.testing.expectEqual(@as(u8, 12), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.pc);
}

test "Step DEC r works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x3D; // DEC A
    cpu.a = 0x12;
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x11), cpu.a);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.pc);
}

test "8bit decrement correctly sets flags" {
    var cpu = Cpu.init();
    cpu.f = .{ .c = true, .h = true, .n = true, .z = true };

    // Test decrementing 0x02 to 0x01
    const result = dec8(&cpu, 0x02);
    try std.testing.expectEqual(@as(u8, 0x01), result);
    try std.testing.expectEqual(false, cpu.f.z);
    try std.testing.expectEqual(true, cpu.f.n);
    try std.testing.expectEqual(false, cpu.f.h);
    try std.testing.expectEqual(true, cpu.f.c);

    // Test decrementing 0x01 to 0x00
    const result2 = dec8(&cpu, 0x01);
    try std.testing.expectEqual(@as(u8, 0x00), result2);
    try std.testing.expectEqual(true, cpu.f.z);
    try std.testing.expectEqual(true, cpu.f.n);
    try std.testing.expectEqual(false, cpu.f.h);
    try std.testing.expectEqual(true, cpu.f.c);

    // Test decrementing 0x00 to 0xFF
    const result3 = dec8(&cpu, 0x00);
    try std.testing.expectEqual(@as(u8, 0xFF), result3);
    try std.testing.expectEqual(false, cpu.f.z);
    try std.testing.expectEqual(true, cpu.f.n);
    try std.testing.expectEqual(true, cpu.f.h);
    try std.testing.expectEqual(true, cpu.f.c);

    // Test decrementing 0x10 to 0x0F
    const result4 = dec8(&cpu, 0x10);
    try std.testing.expectEqual(@as(u8, 0x0F), result4);
    try std.testing.expectEqual(false, cpu.f.z);
    try std.testing.expectEqual(true, cpu.f.n);
    try std.testing.expectEqual(true, cpu.f.h);
    try std.testing.expectEqual(true, cpu.f.c);

    // Test if C is preserved
    cpu.f = .{ .c = false, .h = true, .n = true, .z = true };
    const result5 = dec8(&cpu, 0x02);
    try std.testing.expectEqual(@as(u8, 0x01), result5);
    try std.testing.expectEqual(false, cpu.f.z);
    try std.testing.expectEqual(true, cpu.f.n);
    try std.testing.expectEqual(false, cpu.f.h);
    try std.testing.expectEqual(false, cpu.f.c);
}

test "8bit increment correctly sets flags" {
    var cpu = Cpu.init();
    cpu.f = .{ .c = true, .h = true, .n = true, .z = true };

    // Test incrementing 0x00 to 0x01
    const result = inc8(&cpu, 0x00);
    try std.testing.expectEqual(@as(u8, 0x01), result);
    try std.testing.expectEqual(false, cpu.f.z);
    try std.testing.expectEqual(false, cpu.f.n);
    try std.testing.expectEqual(false, cpu.f.h);
    try std.testing.expectEqual(true, cpu.f.c);

    // Test incrementing 0xFF to 0x00
    const result2 = inc8(&cpu, 0xFF);
    try std.testing.expectEqual(@as(u8, 0x00), result2);
    try std.testing.expectEqual(true, cpu.f.z);
    try std.testing.expectEqual(false, cpu.f.n);
    try std.testing.expectEqual(true, cpu.f.h);
    try std.testing.expectEqual(true, cpu.f.c);

    // Test incrementing 0x0F to 0x10
    const result3 = inc8(&cpu, 0x0F);
    try std.testing.expectEqual(@as(u8, 0x10), result3);
    try std.testing.expectEqual(false, cpu.f.z);
    try std.testing.expectEqual(false, cpu.f.n);
    try std.testing.expectEqual(true, cpu.f.h);
    try std.testing.expectEqual(true, cpu.f.c);

    // Test if C is preserved
    cpu.f = .{ .c = false, .h = true, .n = true, .z = true };
    const result4 = inc8(&cpu, 0x00);
    try std.testing.expectEqual(@as(u8, 0x01), result4);
    try std.testing.expectEqual(false, cpu.f.z);
    try std.testing.expectEqual(false, cpu.f.n);
    try std.testing.expectEqual(false, cpu.f.h);
    try std.testing.expectEqual(false, cpu.f.c);
}

test "LD r1, r2 works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x41; // LD B, C
    cpu.b = 0x12;
    cpu.c = 0x42;
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x42), cpu.b);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.pc);
}

test "LD r1, n works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x06; // LD B, n
    fixture.rom[0x0101] = 0x42; // n
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x42), cpu.b);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.pc);
}

test "LD (HL), n works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x36; // LD (HL), n
    fixture.rom[0x0101] = 0x42; // n
    cpu.setHL(0xCDEF);
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xCDEF));
    try std.testing.expectEqual(@as(u8, 12), cycles);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.pc);
}

test "LD A, (HL) works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x7E; // LD A, (HL)
    cpu.setHL(0xCDEF);
    bus.write(0xCDEF, 0x42);
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x42), cpu.a);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.pc);
}

test "LD (HL), r works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x77; // LD (HL), A
    cpu.setHL(0xCDEF);
    cpu.a = 0x42;
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xCDEF));
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.pc);
}

test "Step HALT" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x76; // HALT
    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.pc);
    try std.testing.expectEqual(@as(u8, 4), cycles);
}

test "GetReg8 reads from right registers" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.setReg8(bus, 0, 0x12);
    try std.testing.expectEqual(@as(u8, 0x12), cpu.getReg8(bus, 0));

    cpu.setReg8(bus, 1, 0x34);
    try std.testing.expectEqual(@as(u8, 0x34), cpu.getReg8(bus, 1));

    cpu.setReg8(bus, 2, 0x56);
    try std.testing.expectEqual(@as(u8, 0x56), cpu.getReg8(bus, 2));

    cpu.setReg8(bus, 3, 0x78);
    try std.testing.expectEqual(@as(u8, 0x78), cpu.getReg8(bus, 3));

    cpu.setReg8(bus, 4, 0x9A);
    try std.testing.expectEqual(@as(u8, 0x9A), cpu.getReg8(bus, 4));

    cpu.setReg8(bus, 5, 0xBC);
    try std.testing.expectEqual(@as(u8, 0xBC), cpu.getReg8(bus, 5));

    cpu.setHL(0xCDEF);
    bus.write(0xCDEF, 0xDE);
    try std.testing.expectEqual(@as(u8, 0xDE), cpu.getReg8(bus, 6));

    cpu.setReg8(bus, 7, 0xF1);
    try std.testing.expectEqual(@as(u8, 0xF1), cpu.getReg8(bus, 7));
}

test "setReg8 writes to right registers" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.setReg8(bus, 0, 0x12);
    try std.testing.expectEqual(@as(u8, 0x12), cpu.b);

    cpu.setReg8(bus, 1, 0x34);
    try std.testing.expectEqual(@as(u8, 0x34), cpu.c);

    cpu.setReg8(bus, 2, 0x56);
    try std.testing.expectEqual(@as(u8, 0x56), cpu.d);

    cpu.setReg8(bus, 3, 0x78);
    try std.testing.expectEqual(@as(u8, 0x78), cpu.e);

    cpu.setReg8(bus, 4, 0x9A);
    try std.testing.expectEqual(@as(u8, 0x9A), cpu.h);

    cpu.setReg8(bus, 5, 0xBC);
    try std.testing.expectEqual(@as(u8, 0xBC), cpu.l);

    cpu.setHL(0xCDEF);
    cpu.setReg8(bus, 6, 0xAB);
    try std.testing.expectEqual(@as(u8, 0xAB), bus.read(0xCDEF));

    cpu.setReg8(bus, 7, 0xF1);
    try std.testing.expectEqual(@as(u8, 0xF1), cpu.a);
}

test "Step JP nn" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xC3; // JP
    fixture.rom[0x0101] = 0x34; // low byte of address
    fixture.rom[0x0102] = 0x12; // high byte of address

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.pc);
    try std.testing.expectEqual(@as(u8, 16), cycles);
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
