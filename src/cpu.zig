const std = @import("std");
const Bus = @import("bus.zig");
const alu = @import("alu.zig");
const Registers = @import("registers.zig");
const TestFixture = @import("test_util.zig").TestFixture;

const Cpu = @This();

regs: Registers,

pub fn init() Cpu {
    return .{ .regs = Registers.init() };
}

pub fn step(self: *Cpu, bus: *Bus) u8 {
    const opcode = self.fetch8(bus);

    switch (opcode) {
        0x00 => return 4, // NOP
        0xC3 => { // JP nn
            self.regs.pc = self.fetch16(bus);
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
            const result = alu.inc8(&self.regs.f, old);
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
            const result = alu.dec8(&self.regs.f, old);
            self.setReg8(bus, r_index, result);

            // cycles
            if (r_index == 6) {
                return 12;
            } else {
                return 4;
            }
        },
        0x80...0xBF => { // ALU register operations
            const op: u3 = @truncate(opcode >> 3);
            const source: u3 = @truncate(opcode);

            const value = self.getReg8(bus, source);

            self.regs.a = alu.alu(&self.regs.f, op, self.regs.a, value);

            if (source == 6) {
                return 8;
            } else {
                return 4;
            }
        },
        0xC6, 0xCE, 0xD6, 0xDE, 0xE6, 0xEE, 0xF6, 0xFE => { // ALU immediate operations
            const op: u3 = @truncate(opcode >> 3);
            const value = self.fetch8(bus);

            self.regs.a = alu.alu(&self.regs.f, op, self.regs.a, value);

            return 8;
        },
        else => std.debug.panic("Unknown opcode: {x}; pc: {x}", .{ opcode, self.regs.pc -% 1 }),
    }
}

fn fetch8(self: *Cpu, bus: *Bus) u8 {
    const value = bus.read(self.regs.pc);
    self.regs.pc +%= 1;
    return value;
}

fn fetch16(self: *Cpu, bus: *Bus) u16 {
    const low = bus.read(self.regs.pc);
    self.regs.pc +%= 1;
    const high = bus.read(self.regs.pc);
    self.regs.pc +%= 1;
    return (@as(u16, high) << 8) | @as(u16, low);
}

fn getReg8(self: *const Cpu, bus: *Bus, index: u3) u8 {
    return switch (index) {
        0 => self.regs.b,
        1 => self.regs.c,
        2 => self.regs.d,
        3 => self.regs.e,
        4 => self.regs.h,
        5 => self.regs.l,
        6 => {
            const addr = self.regs.getHL();
            return bus.read(addr);
        },
        7 => self.regs.a,
    };
}

fn setReg8(self: *Cpu, bus: *Bus, index: u3, value: u8) void {
    switch (index) {
        0 => self.regs.b = value,
        1 => self.regs.c = value,
        2 => self.regs.d = value,
        3 => self.regs.e = value,
        4 => self.regs.h = value,
        5 => self.regs.l = value,
        6 => {
            const addr = self.regs.getHL();
            bus.write(addr, value);
        },
        7 => self.regs.a = value,
    }
}

test "Step ADD r1, r2 works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();

    cpu.regs.a = 0x12;
    cpu.regs.b = 0x34;

    fixture.rom[0x0100] = 0x80; // ADD A, B

    const cycles = cpu.step(&fixture.bus);
    try std.testing.expectEqual(4, cycles);
    try std.testing.expectEqual(@as(u8, 0x46), cpu.regs.a);
    try std.testing.expectEqual(0x0101, cpu.regs.pc);
}

test "Step ADD r1, (HL) works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();

    cpu.regs.a = 0x12;
    cpu.regs.setHL(0xCDEF);
    fixture.bus.write(0xCDEF, 0x34);

    fixture.rom[0x0100] = 0x86; // ADD A, (HL)

    const cycles = cpu.step(&fixture.bus);
    try std.testing.expectEqual(8, cycles);
    try std.testing.expectEqual(@as(u8, 0x46), cpu.regs.a);
    try std.testing.expectEqual(0x0101, cpu.regs.pc);
}

test "Step ADD r, n works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();

    cpu.regs.a = 0x12;

    fixture.rom[0x0100] = 0xC6; // ADD A, n
    fixture.rom[0x0101] = 0x34; // n = 0x34

    const cycles = cpu.step(&fixture.bus);
    try std.testing.expectEqual(8, cycles);
    try std.testing.expectEqual(@as(u8, 0x46), cpu.regs.a);
    try std.testing.expectEqual(0x0102, cpu.regs.pc);
}

test "Step XOR A works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();

    cpu.regs.a = 0x12;

    fixture.rom[0x0100] = 0xAF; // XOR A

    const cycles = cpu.step(&fixture.bus);
    try std.testing.expectEqual(4, cycles);
    try std.testing.expectEqual(@as(u8, 0x00), cpu.regs.a);
    try std.testing.expectEqual(0x0101, cpu.regs.pc);
}

test "Step INC r works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x04; // INC B
    cpu.regs.b = 0x12;
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x13), cpu.regs.b);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
}

test "Step INC (HL) works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x34; // INC (HL)
    cpu.regs.setHL(0xCDEF);
    bus.write(0xCDEF, 0x12);
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x13), bus.read(0xCDEF));
    try std.testing.expectEqual(@as(u8, 12), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
}

test "Step DEC r works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x3D; // DEC A
    cpu.regs.a = 0x12;
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x11), cpu.regs.a);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
}

test "LD r1, r2 works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x41; // LD B, C
    cpu.regs.b = 0x12;
    cpu.regs.c = 0x42;
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x42), cpu.regs.b);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
}

test "LD r1, n works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x06; // LD B, n
    fixture.rom[0x0101] = 0x42; // n
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x42), cpu.regs.b);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
}

test "LD (HL), n works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x36; // LD (HL), n
    fixture.rom[0x0101] = 0x42; // n
    cpu.regs.setHL(0xCDEF);
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xCDEF));
    try std.testing.expectEqual(@as(u8, 12), cycles);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
}

test "LD A, (HL) works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x7E; // LD A, (HL)
    cpu.regs.setHL(0xCDEF);
    bus.write(0xCDEF, 0x42);
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x42), cpu.regs.a);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
}

test "LD (HL), r works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x77; // LD (HL), A
    cpu.regs.setHL(0xCDEF);
    cpu.regs.a = 0x42;
    const cycles = cpu.step(bus);

    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xCDEF));
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
}

test "Step HALT" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x76; // HALT
    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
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

    cpu.regs.setHL(0xCDEF);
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
    try std.testing.expectEqual(@as(u8, 0x12), cpu.regs.b);

    cpu.setReg8(bus, 1, 0x34);
    try std.testing.expectEqual(@as(u8, 0x34), cpu.regs.c);

    cpu.setReg8(bus, 2, 0x56);
    try std.testing.expectEqual(@as(u8, 0x56), cpu.regs.d);

    cpu.setReg8(bus, 3, 0x78);
    try std.testing.expectEqual(@as(u8, 0x78), cpu.regs.e);

    cpu.setReg8(bus, 4, 0x9A);
    try std.testing.expectEqual(@as(u8, 0x9A), cpu.regs.h);

    cpu.setReg8(bus, 5, 0xBC);
    try std.testing.expectEqual(@as(u8, 0xBC), cpu.regs.l);

    cpu.regs.setHL(0xCDEF);
    cpu.setReg8(bus, 6, 0xAB);
    try std.testing.expectEqual(@as(u8, 0xAB), bus.read(0xCDEF));

    cpu.setReg8(bus, 7, 0xF1);
    try std.testing.expectEqual(@as(u8, 0xF1), cpu.regs.a);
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
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 16), cycles);
}

test "Step NOP" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x00; // NOP
    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 4), cycles);
}

test "Fetch 8-bit value" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x42;
    try std.testing.expectEqual(@as(u8, 0x42), cpu.fetch8(bus));
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
}

test "Fetch 8-bit wraparound" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.pc = 0xFFFF;
    bus.write(0xFFFF, 0x42);
    try std.testing.expectEqual(@as(u8, 0x42), cpu.fetch8(bus));
    try std.testing.expectEqual(@as(u16, 0x0000), cpu.regs.pc);
}

test "Fetch 16-bit value" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    fixture.rom[0x0100] = 0x34;
    fixture.rom[0x0101] = 0x12;

    try std.testing.expectEqual(@as(u16, 0x1234), cpu.fetch16(bus));
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
}

test "Fetch 16-bit wraparound" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.pc = 0xFFFF;
    bus.write(0xFFFF, 0x34);
    fixture.rom[0x0000] = 0x12;

    try std.testing.expectEqual(@as(u16, 0x1234), cpu.fetch16(bus));
    try std.testing.expectEqual(@as(u16, 0x0001), cpu.regs.pc);
}
