const std = @import("std");
const Bus = @import("bus.zig");
const alu = @import("alu.zig");
const shifts = @import("shifts.zig");
const Registers = @import("registers.zig");
const Timer = @import("timer.zig");
const TestFixture = @import("test_util.zig").TestFixture;

const Cpu = @This();

regs: Registers,

ime: bool,
ime_delay: bool,

halted: bool,

pub fn init() Cpu {
    return .{ .regs = Registers.init(), .ime = false, .ime_delay = false, .halted = false };
}

pub fn step(self: *Cpu, bus: *Bus) u8 {
    const pending = bus.pendingInterrupts();

    if (self.halted) {
        if (pending != 0) {
            self.halted = false;
        } else {
            return 4; // 4 cycles for HALT
        }
    }

    if (self.ime and pending != 0) {
        // pending is non-zero and at most 5 bits wide, so the position fits in u3
        const position: u3 = @truncate(@ctz(pending));
        const mask: u8 = @as(u8, 1) << position;
        self.ime = false;

        bus.clearInterrupt(mask);
        push16(self, bus, self.regs.pc);

        self.regs.pc = 0x40 + (@as(u16, position) * 8);
        return 20; // 20 cycles for interrupt handling
    }

    const opcode = self.fetch8(bus);

    const apply_ime_delay = self.ime_delay;
    const cycles_used = self.executeOpcode(bus, opcode);

    if (apply_ime_delay and self.ime_delay) {
        self.ime_delay = false;
        self.ime = true;
    }

    return cycles_used;
}

fn executeOpcode(self: *Cpu, bus: *Bus, opcode: u8) u8 {
    switch (opcode) {
        0x00 => return 4, // NOP
        0xC3 => { // JP nn
            self.regs.pc = self.fetch16(bus);
            return 16;
        },
        0x76 => { // HALT
            // TODO: HALT bug (ime off with an interrupt already pending)
            self.halted = true;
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
        0x18 => { // JR n
            const offset = self.fetch8(bus);
            const signed_offset: i8 = @bitCast(offset);
            const windened_offset = @as(i16, signed_offset);
            self.regs.pc +%= @bitCast(windened_offset);

            return 12;
        },
        0x20, 0x28, 0x30, 0x38 => { // JR cc, n
            const offset = self.fetch8(bus);
            const signed_offset: i8 = @bitCast(offset);
            const windened_offset = @as(i16, signed_offset);

            const condition_code: u2 = @truncate(opcode >> 3);
            const condition_met = self.checkCondition(condition_code);

            if (condition_met) {
                self.regs.pc +%= @bitCast(windened_offset);
                return 12;
            } else {
                return 8;
            }
        },
        0xC2, 0xCA, 0xD2, 0xDA => { // JP cc, nn
            const target_addr = self.fetch16(bus);
            const condition_code: u2 = @truncate(opcode >> 3);
            const condition_met = self.checkCondition(condition_code);

            if (condition_met) {
                self.regs.pc = target_addr;
                return 16;
            } else {
                return 12;
            }
        },
        0xE9 => { // JP (HL)
            self.regs.pc = self.regs.getHL();
            return 4;
        },
        0xCD => { // CALL nn
            const target_addr = self.fetch16(bus);
            self.push16(bus, self.regs.pc);
            self.regs.pc = target_addr;
            return 24;
        },
        0xC4, 0xCC, 0xD4, 0xDC => { // CALL cc, nn
            const target_addr = self.fetch16(bus);
            const condition_code: u2 = @truncate(opcode >> 3);
            const condition_met = self.checkCondition(condition_code);

            if (condition_met) {
                self.push16(bus, self.regs.pc);
                self.regs.pc = target_addr;
                return 24;
            } else {
                return 12;
            }
        },
        0xC9 => { // RET
            const return_addr = self.pop16(bus);
            self.regs.pc = return_addr;
            return 16;
        },
        0xC0, 0xC8, 0xD0, 0xD8 => { // RET cc
            const condition_code: u2 = @truncate(opcode >> 3);
            const condition_met = self.checkCondition(condition_code);

            if (condition_met) {
                const return_addr = self.pop16(bus);
                self.regs.pc = return_addr;
                return 20;
            } else {
                return 8;
            }
        },
        0xD9 => { // RETI
            self.ime = true;
            const return_addr = self.pop16(bus);
            self.regs.pc = return_addr;
            return 16;
        },
        0xC7, 0xCF, 0xD7, 0xDF, 0xE7, 0xEF, 0xF7, 0xFF => { // RST n
            const target_addr: u16 = @as(u16, (opcode & 0x38));
            self.push16(bus, self.regs.pc);
            self.regs.pc = target_addr;

            return 16;
        },
        0xC5, 0xD5, 0xE5, 0xF5 => { // PUSH rr
            const r_index: u2 = @truncate(opcode >> 4);
            const value = switch (r_index) {
                0 => self.regs.getBC(),
                1 => self.regs.getDE(),
                2 => self.regs.getHL(),
                3 => self.regs.getAF(),
            };
            self.push16(bus, value);
            return 16;
        },
        0xC1, 0xD1, 0xE1, 0xF1 => { // POP rr
            const r_index: u2 = @truncate(opcode >> 4);
            const value = self.pop16(bus);
            switch (r_index) {
                0 => self.regs.setBC(value),
                1 => self.regs.setDE(value),
                2 => self.regs.setHL(value),
                3 => self.regs.setAF(value),
            }
            return 12;
        },
        0x01, 0x11, 0x21, 0x31 => { // LD rr, nn
            const r_index: u2 = @truncate(opcode >> 4);
            const value = self.fetch16(bus);
            setReg16(self, r_index, value);
            return 12;
        },
        0x02, 0x12, 0x22, 0x32, 0x0A, 0x1A, 0x2A, 0x3A => { // LD (rr), A / LD A, (rr)
            const r_index: u2 = @truncate(opcode >> 4);
            const is_load: bool = (opcode & 0x08) != 0;

            const addr = switch (r_index) {
                0 => self.regs.getBC(),
                1 => self.regs.getDE(),
                2, 3 => blk: {
                    const hl_addr = self.regs.getHL();
                    if (r_index == 2) {
                        self.regs.setHL(hl_addr +% 1);
                    } else {
                        self.regs.setHL(hl_addr -% 1);
                    }
                    break :blk hl_addr;
                },
            };

            if (is_load) {
                const value = bus.read(addr);
                self.regs.a = value;
            } else {
                bus.write(addr, self.regs.a);
            }

            return 8;
        },
        0xF3 => { // DI
            self.ime = false;
            self.ime_delay = false;
            return 4;
        },
        0xFB => { // EI
            self.ime_delay = true;
            return 4;
        },
        0xEA, 0xFA => { // LD (nn), A / LD A, (nn)
            const addr = self.fetch16(bus);
            if (opcode == 0xEA) {
                bus.write(addr, self.regs.a);
            } else {
                self.regs.a = bus.read(addr);
            }
            return 16;
        },
        0xE0, 0xF0 => { // LDH (n), A / LDH A, (n)
            const offset = self.fetch8(bus);
            const addr: u16 = 0xFF00 + @as(u16, offset);
            if (opcode == 0xE0) {
                bus.write(addr, self.regs.a);
            } else {
                self.regs.a = bus.read(addr);
            }
            return 12;
        },
        0xE2, 0xF2 => { // LD (C), A / LC A, (C)
            const offset = self.regs.c;
            const addr: u16 = 0xFF00 + @as(u16, offset);
            if (opcode == 0xE2) {
                bus.write(addr, self.regs.a);
            } else {
                self.regs.a = bus.read(addr);
            }
            return 8;
        },
        0x03, 0x13, 0x23, 0x33, 0x0B, 0x1B, 0x2B, 0x3B => { // INC rr / DEC rr
            const is_inc: bool = (opcode & 0x08) == 0;
            const r_index: u2 = @truncate(opcode >> 4);
            const current_value = self.getReg16(r_index);
            const new_value = if (is_inc) current_value +% 1 else current_value -% 1;
            self.setReg16(r_index, new_value);
            return 8;
        },
        0xCB => { // CB-prefixed instructions
            const cb_opcode = self.fetch8(bus);
            return executeCbOpcode(self, bus, cb_opcode);
        },
        0x07, 0x0F, 0x17, 0x1F => { // RLCA, RRCA, RLA, RRA
            const op: u3 = @truncate(opcode >> 3);
            const old_value = self.regs.a;
            const new_value = shifts.rotateShift(&self.regs.f, op, old_value);
            self.regs.a = new_value;
            self.regs.f.z = false;
            return 4;
        },
        0x09, 0x19, 0x29, 0x39 => { // ADD HL, rr
            const r_index: u2 = @truncate(opcode >> 4);
            const current_value = self.regs.getHL();
            const add_value = self.getReg16(r_index);

            const result = @as(u32, current_value) + @as(u32, add_value);
            self.regs.setHL(@truncate(result));

            const is_half_carry = ((current_value & 0x0FFF) + (add_value & 0x0FFF)) > 0x0FFF;
            const is_carry = result > 0xFFFF;

            self.regs.f.n = false;
            self.regs.f.h = is_half_carry;
            self.regs.f.c = is_carry;

            return 8;
        },
        0x2F => { // CPL
            self.regs.a = ~self.regs.a;
            self.regs.f.n = true;
            self.regs.f.h = true;
            return 4;
        },
        0x37 => { // SCF
            self.regs.f.n = false;
            self.regs.f.h = false;
            self.regs.f.c = true;
            return 4;
        },
        0x3F => { // CCF
            self.regs.f.n = false;
            self.regs.f.h = false;
            self.regs.f.c = !self.regs.f.c;
            return 4;
        },
        0x08 => { // LD (nn), SP
            const addr = self.fetch16(bus);
            bus.write16(addr, self.regs.sp);
            return 20;
        },
        0xF9 => { // LD SP, HL
            self.regs.sp = self.regs.getHL();
            return 8;
        },
        0xE8 => { // ADD SP, e
            const offset = self.fetch8(bus);
            const result = self.addSpOffset(offset);

            self.regs.sp = result;

            return 16;
        },
        0xF8 => { // LD HL, SP+e
            const offset = self.fetch8(bus);
            const result = self.addSpOffset(offset);

            self.regs.setHL(result);

            return 12;
        },
        0x27 => { // DAA
            const old_value = self.regs.a;
            var adjustment: u8 = 0;

            if (!self.regs.f.n) {
                if (self.regs.f.h or (old_value & 0x0F) > 9) {
                    adjustment |= 0x06;
                }

                if (self.regs.f.c or (old_value > 0x99)) {
                    adjustment |= 0x60;
                    self.regs.f.c = true;
                }

                self.regs.a = old_value +% adjustment;
            } else {
                if (self.regs.f.h) {
                    adjustment |= 0x06;
                }
                if (self.regs.f.c) {
                    adjustment |= 0x60;
                }
                self.regs.a = old_value -% adjustment;
            }

            self.regs.f.z = self.regs.a == 0;
            self.regs.f.h = false;

            return 4;
        },
        0x10 => { // STOP
            _ = self.fetch8(bus);

            bus.timer.counter = 0;
            return 4;
        },
        else => std.debug.panic("Unknown opcode: {x}; pc: {x}", .{ opcode, self.regs.pc -% 1 }),
    }
}

fn addSpOffset(self: *Cpu, offset: u8) u16 {
    const signed_offset: i8 = @bitCast(offset);
    const windened_offset = @as(i16, signed_offset);
    const unsigned_windened_offset: u16 = @bitCast(windened_offset);

    const result: u16 = self.regs.sp +% unsigned_windened_offset;

    self.regs.f.z = false;
    self.regs.f.n = false;
    self.regs.f.c = ((self.regs.sp & 0xFF) + @as(u16, offset)) > 0xFF;
    self.regs.f.h = ((self.regs.sp & 0x0F) + (offset & 0x0F)) > 0x0F;

    return result;
}

fn executeCbOpcode(self: *Cpu, bus: *Bus, opcode: u8) u8 {
    const r_index: u3 = @truncate(opcode);
    const op: u3 = @truncate(opcode >> 3);
    const group: u2 = @truncate(opcode >> 6);

    const old_value = self.getReg8(bus, r_index);

    switch (group) {
        0 => { // RLC, RRC, RL, RR, SLA, SRA, SWAP, SRL
            const new_value = shifts.rotateShift(&self.regs.f, op, old_value);
            setReg8(self, bus, r_index, new_value);
        },
        1 => { // BIT b, r
            const bit_mask = @as(u8, 1) << op;
            self.regs.f.z = (old_value & bit_mask) == 0;
            self.regs.f.n = false;
            self.regs.f.h = true;
        },
        2 => { // RES b, r
            const bit_mask = ~(@as(u8, 1) << op);
            const new_value = old_value & bit_mask;
            setReg8(self, bus, r_index, new_value);
        },
        3 => { // SET b, r
            const bit_mask = @as(u8, 1) << op;
            const new_value = old_value | bit_mask;
            setReg8(self, bus, r_index, new_value);
        },
    }

    // cycles
    if (group != 1) {
        if (r_index == 6) {
            return 16;
        } else {
            return 8;
        }
    } else {
        if (r_index == 6) {
            return 12;
        } else {
            return 8;
        }
    }
}

fn checkCondition(self: *const Cpu, condition_code: u2) bool {
    return switch (condition_code) {
        0 => !self.regs.f.z, // NZ
        1 => self.regs.f.z, // Z
        2 => !self.regs.f.c, // NC
        3 => self.regs.f.c, // C
    };
}

fn push16(self: *Cpu, bus: *Bus, value: u16) void {
    const low: u8 = @truncate(value);
    const high: u8 = @truncate(value >> 8);
    self.regs.sp -%= 1;
    bus.write(self.regs.sp, high);
    self.regs.sp -%= 1;
    bus.write(self.regs.sp, low);
}

fn pop16(self: *Cpu, bus: *Bus) u16 {
    const low = bus.read(self.regs.sp);
    self.regs.sp +%= 1;
    const high = bus.read(self.regs.sp);
    self.regs.sp +%= 1;
    return (@as(u16, high) << 8) | @as(u16, low);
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

fn getReg16(self: *const Cpu, index: u2) u16 {
    return switch (index) {
        0 => self.regs.getBC(),
        1 => self.regs.getDE(),
        2 => self.regs.getHL(),
        3 => self.regs.sp,
    };
}

fn setReg16(self: *Cpu, index: u2, value: u16) void {
    switch (index) {
        0 => self.regs.setBC(value),
        1 => self.regs.setDE(value),
        2 => self.regs.setHL(value),
        3 => self.regs.sp = value,
    }
}

test "Step STOP works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x10; // STOP instruction
    fixture.rom[0x0101] = 0x00; // STOP instruction

    bus.timer.counter = 0xABCD;

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc); // Check that the PC was incremented
    try std.testing.expectEqual(0, bus.timer.read(Timer.DIV_ADDR)); // Check that the DIV register was reset to 0
    try std.testing.expectEqual(0, bus.timer.counter); // Check that the timer counter was not reset
}

test "CPU stays halted with nothing pending" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.b = 0x40;

    fixture.rom[0x0100] = 0x76; // HALT instruction
    fixture.rom[0x0101] = 0x04; // INC B instruction

    const cycles1 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles1);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc); // Check that the PC was incremented
    try std.testing.expectEqual(true, cpu.halted); // Check that the CPU is halted

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc); // Check that the PC was not changed
    try std.testing.expectEqual(0x40, cpu.regs.b);

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles3);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc); // Check that the PC was not changed
    try std.testing.expectEqual(0x40, cpu.regs.b);
}

test "CPU waked with ime on and pending interrupt" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.ime = true;

    fixture.rom[0x0100] = 0x76; // HALT instruction
    bus.write(0xFFFF, 0x04); // Enable Timer interrupt

    const cycles1 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles1);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(true, cpu.halted); // Check that the CPU is not halted

    bus.write(0xFF0F, 0x04); // Request Timer interrupt

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 20), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0050), cpu.regs.pc); // Check that the PC was changed to the interrupt handler
    try std.testing.expectEqual(false, cpu.halted); // Check that the CPU is not halted
}

test "CPU waked with ime off and pending interrupt" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.ime = false;
    cpu.regs.b = 0x40;

    fixture.rom[0x0100] = 0x76; // HALT instruction
    fixture.rom[0x0101] = 0x04; // INC B instruction
    bus.write(0xFFFF, 0x04); // Enable Timer interrupt

    const cycles1 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles1);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(true, cpu.halted); // Check that the CPU is not halted

    bus.write(0xFF0F, 0x04); // Request Timer interrupt

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc); // Check that the PC was incremented
    try std.testing.expectEqual(0x41, cpu.regs.b); // Check that the INC B instruction was executed
    try std.testing.expectEqual(false, cpu.halted); // Check that the CPU is not halted
    try std.testing.expectEqual(0xE4, bus.read(0xFF0F)); // Check that IME is still false
}

test "CPU does not wake for disabled interrupts" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.ime = false;

    fixture.rom[0x0100] = 0x76; // HALT instruction

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc); // Check that the PC was incremented
    try std.testing.expectEqual(true, cpu.halted); // Check that the CPU is halted

    bus.write(0xFF0F, 0x04); // Request Timer interrupt
    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc); // Check that the PC was incremented
    try std.testing.expectEqual(true, cpu.halted); // Check that the CPU is still halted
}

test "CPU EI then HALT then interrupt works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xFB; // EI instruction
    fixture.rom[0x0101] = 0x76; // HALT instruction
    bus.write(0xFFFF, 0x04); // Enable Timer interrupt

    const cycles1 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles1);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc); // Check that the PC was incremented
    try std.testing.expectEqual(false, cpu.halted); // Check that the CPU is not halted
    try std.testing.expectEqual(false, cpu.ime); // Check that IME is still false
    try std.testing.expectEqual(true, cpu.ime_delay); // Check that IME delay is true

    bus.write(0xFF0F, 0x04); // Request Timer interrupt

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc); // Check that the PC was changed to the interrupt handler
    try std.testing.expectEqual(true, cpu.halted); // Check that the CPU is not halted

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 20), cycles3);
    try std.testing.expectEqual(@as(u16, 0x0050), cpu.regs.pc); // Check that the PC was changed to the interrupt handler
    try std.testing.expectEqual(false, cpu.halted); // Check that the CPU is not halted
    try std.testing.expectEqual(false, cpu.ime_delay); // Check that IME delay is false
    try std.testing.expectEqual(false, cpu.ime); // Check that IME is false
    try std.testing.expectEqual(0x0102, bus.read16(cpu.regs.sp)); // Check that the return address was pushed onto the stack
}

test "Step HALT works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x76; // HALT instruction

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc); // Check that the PC was incremented
    try std.testing.expectEqual(true, cpu.halted); // Check that the CPU is halted
}

test "Basic interrupt handling works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    const initial_sp = cpu.regs.sp;
    const initial_pc = cpu.regs.pc;

    cpu.ime = true;
    bus.write(0xFF0F, 0x04); // Request Timer interrupt
    bus.write(0xFFFF, 0x04); // Enable Timer interrupt

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 20), cycles);
    try std.testing.expectEqual(@as(u16, 0x0050), cpu.regs.pc);
    try std.testing.expectEqual(false, cpu.ime);
    try std.testing.expectEqual(initial_sp - 2, cpu.regs.sp);
    try std.testing.expectEqual(initial_pc, bus.read16(cpu.regs.sp)); // Check that the return address was pushed onto the stack
    try std.testing.expectEqual(0xE0, bus.read(0xFF0F)); // Check that the interrupt flag was cleared
}

test "All five interrupts can be handled" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.ime = true;
    bus.write(0xFFFF, 0x1F); // Enable all interrupts

    for (0..5) |i| {
        const interrupt_bit: u3 = @truncate(i);
        const interrupt_mask: u8 = @as(u8, 1) << interrupt_bit;
        bus.write(0xFF0F, interrupt_mask); // Request interrupt
        const cycles = cpu.step(bus);
        try std.testing.expectEqual(@as(u8, 20), cycles);
        try std.testing.expectEqual(@as(u16, 0x40 + (@as(u16, interrupt_bit) * 8)), cpu.regs.pc);
        try std.testing.expectEqual(false, cpu.ime);
        try std.testing.expectEqual(0xE0, bus.read(0xFF0F)); // Check that the interrupt flag was cleared
        cpu.ime = true; // Re-enable interrupts for the next iteration
    }
}

test "Interrupt priority works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.ime = true;
    bus.write(0xFFFF, 0x1F); // Enable all interrupts
    bus.write(0xFF0F, 0x1F); // Request all interrupts

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 20), cycles);
    try std.testing.expectEqual(@as(u16, 0x40), cpu.regs.pc); // Check that the highest priority interrupt was handled first
    try std.testing.expectEqual(0b11111110, bus.read(0xFF0F)); // Check that the interrupt flag was cleared
}

test "Interrupt not taken works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.ime = false;
    bus.write(0xFFFF, 0x1F); // Enable all interrupts
    bus.write(0xFF0F, 0x1F); // Request all interrupts

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc); // Check that the PC was not changed
    try std.testing.expectEqual(0b11111111, bus.read(0xFF0F)); // Check that the interrupt flag was not cleared

    bus.write(0xFFFF, 0x00); // Disable all interrupts
    bus.write(0xFF0F, 0x1F); // Request all interrupts

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc); // Check that the PC was not changed
    try std.testing.expectEqual(0b11111111, bus.read(0xFF0F)); // Check that the interrupt flag was not cleared

    bus.write(0xFFFF, 0x1F); // Enable all interrupts
    bus.write(0xFF0F, 0x00); // Request no interrupts

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles3);
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc); // Check that the PC was not changed
    try std.testing.expectEqual(0b11100000, bus.read(0xFF0F)); // Check that the interrupt flag was not cleared
}

test "Interrupt no re-entry works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.ime = true;
    bus.write(0xFFFF, 0x1F); // Enable all interrupts
    bus.write(0xFF0F, 0x1F); // Request all interrupts

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 20), cycles);
    try std.testing.expectEqual(@as(u16, 0x40), cpu.regs.pc); // Check that the highest priority interrupt was handled first
    try std.testing.expectEqual(false, cpu.ime);

    try std.testing.expectEqual(0b11111110, bus.read(0xFF0F)); // Check that the interrupt flag was cleared

    // Attempt to take another interrupt immediately after the first one
    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x41), cpu.regs.pc); // Check that the PC was not changed
}

test "Interrupt EI delay works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.ime = false;
    bus.write(0xFFFF, 0x1F); // Enable all interrupts
    bus.write(0xFF0F, 0x1F); // Request all interrupts

    fixture.rom[0x0100] = 0xFB; // EI instruction
    fixture.rom[0x0101] = 0x00; // NOP instruction

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc); // Check that the PC was not changed
    try std.testing.expectEqual(false, cpu.ime); // Check that interrupts are still disabled
    try std.testing.expectEqual(true, cpu.ime_delay); // Check that the IME delay is set

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc); // Check that the PC was not changed
    try std.testing.expectEqual(true, cpu.ime); // Check that interrupts are now enabled

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 20), cycles3);
    try std.testing.expectEqual(@as(u16, 0x40), cpu.regs.pc); // Check that the highest priority interrupt was handled first
    try std.testing.expectEqual(false, cpu.ime); // Check that interrupts are now disabled
    try std.testing.expectEqual(false, cpu.ime_delay); // Check that the IME delay is cleared
    try std.testing.expectEqual(0b11111110, bus.read(0xFF0F)); // Check that the interrupt flag was cleared
}

test "Interrupt RETI roundtrip works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.ime = true;
    bus.write(0xFFFF, 0x1F); // Enable all interrupts
    bus.write(0xFF0F, 0x1F); // Request all interrupts

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 20), cycles);
    try std.testing.expectEqual(@as(u16, 0x40), cpu.regs.pc); // Check that the highest priority interrupt was handled first
    try std.testing.expectEqual(false, cpu.ime);

    try std.testing.expectEqual(0b11111110, bus.read(0xFF0F)); // Check that the interrupt flag was cleared

    fixture.rom[0x0040] = 0xD9; // RETI instruction

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 16), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0100), cpu.regs.pc); // Check that the PC was restored to the return address
    try std.testing.expectEqual(true, cpu.ime); // Check that interrupts are now enabled
}

test "Step DAA addition works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.f = .{ .z = false, .n = false, .h = false, .c = false };

    cpu.regs.a = 0x0A;
    fixture.rom[0x0100] = 0x27; // DAA

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x10), cpu.regs.a);

    cpu.regs.f = .{ .z = true, .n = false, .h = false, .c = true };

    cpu.regs.a = 0x9A;
    fixture.rom[0x0101] = 0x27; // DAA

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x00), cpu.regs.a);
    try std.testing.expectEqual(true, cpu.regs.f.z);
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(false, cpu.regs.f.h);
    try std.testing.expectEqual(true, cpu.regs.f.c);

    cpu.regs.f = .{ .z = false, .n = false, .h = true, .c = false };

    cpu.regs.a = 0x0F;
    fixture.rom[0x0102] = 0x27; // DAA

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles3);
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x15), cpu.regs.a);
    try std.testing.expectEqual(false, cpu.regs.f.z);
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(false, cpu.regs.f.h);
    try std.testing.expectEqual(false, cpu.regs.f.c);
}

test "Step DAA subtraction works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.f = .{ .z = false, .n = true, .h = true, .c = false };

    cpu.regs.a = 0x15;
    fixture.rom[0x0100] = 0x27; // DAA

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x0F), cpu.regs.a);
    try std.testing.expectEqual(false, cpu.regs.f.z);
    try std.testing.expectEqual(true, cpu.regs.f.n);
    try std.testing.expectEqual(false, cpu.regs.f.h);
    try std.testing.expectEqual(false, cpu.regs.f.c);

    cpu.regs.f = .{ .z = false, .n = true, .h = false, .c = true };

    cpu.regs.a = 0x00;
    fixture.rom[0x0101] = 0x27; // DAA

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0xA0), cpu.regs.a);
    try std.testing.expectEqual(false, cpu.regs.f.z);
    try std.testing.expectEqual(true, cpu.regs.f.n);
    try std.testing.expectEqual(false, cpu.regs.f.h);
    try std.testing.expectEqual(true, cpu.regs.f.c);
}

test "Step ADD SP, e works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.sp = 0x00FF;
    fixture.rom[0x0100] = 0xE8; // ADD SP, e
    fixture.rom[0x0101] = 0x01; // e = 1

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 16), cycles);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u16, 0x0100), cpu.regs.sp);
    try std.testing.expectEqual(false, cpu.regs.f.z);
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(true, cpu.regs.f.h);
    try std.testing.expectEqual(true, cpu.regs.f.c);

    cpu.regs.sp = 0x0001;
    fixture.rom[0x0102] = 0xE8; // ADD SP, e
    fixture.rom[0x0103] = 0xFF; // e = -1

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 16), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0104), cpu.regs.pc);
    try std.testing.expectEqual(@as(u16, 0x0000), cpu.regs.sp);
    try std.testing.expectEqual(false, cpu.regs.f.z);
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(true, cpu.regs.f.h);
    try std.testing.expectEqual(true, cpu.regs.f.c);

    cpu.regs.sp = 0x1000;
    fixture.rom[0x0104] = 0xE8; // ADD
    fixture.rom[0x0105] = 0xFE; // e = -2

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 16), cycles3);
    try std.testing.expectEqual(@as(u16, 0x0106), cpu.regs.pc);
    try std.testing.expectEqual(@as(u16, 0x0FFE), cpu.regs.sp);
    try std.testing.expectEqual(false, cpu.regs.f.z);
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(false, cpu.regs.f.h);
    try std.testing.expectEqual(false, cpu.regs.f.c);

    cpu.regs.sp = 0xFFF8;
    fixture.rom[0x0106] = 0xE8; // ADD
    fixture.rom[0x0107] = 0x08; // e = 8

    const cycles4 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 16), cycles4);
    try std.testing.expectEqual(@as(u16, 0x0108), cpu.regs.pc);
    try std.testing.expectEqual(@as(u16, 0x0000), cpu.regs.sp);
    try std.testing.expectEqual(false, cpu.regs.f.z);
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(true, cpu.regs.f.h);
    try std.testing.expectEqual(true, cpu.regs.f.c);
}

test "Step LD SP, HL works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.setHL(0x1234);
    fixture.rom[0x0100] = 0xF9; // LD SP, HL

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.sp);
}

test "Step LD (nn), SP works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.sp = 0x1234;
    fixture.rom[0x0100] = 0x08; // LD (nn), SP
    fixture.rom[0x0101] = 0x00; // low byte of address
    fixture.rom[0x0102] = 0xC0; // high byte of address

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 20), cycles);
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);
    try std.testing.expectEqual(@as(u16, 0x1234), bus.read16(0xC000));
    try std.testing.expectEqual(@as(u8, 0x34), bus.read(0xC000));
    try std.testing.expectEqual(@as(u8, 0x12), bus.read(0xC001));
}

test "Step CPL works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.a = 0x55; // 01010101
    fixture.rom[0x0100] = 0x2F; // CPL

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0xAA), cpu.regs.a); // 10101010
    try std.testing.expectEqual(true, cpu.regs.f.n);
    try std.testing.expectEqual(true, cpu.regs.f.h);
}

test "Step SCF works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.f.c = false;
    fixture.rom[0x0100] = 0x37; // SCF

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(true, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(false, cpu.regs.f.h);
}

test "Step CCF works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.f.c = true;
    fixture.rom[0x0100] = 0x3F; // CCF

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(false, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(false, cpu.regs.f.h);

    fixture.rom[0x0101] = 0x3F; // CCF
    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(true, cpu.regs.f.c);
}

test "Step ADD HL, rr works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.f.z = false;

    cpu.regs.setHL(0x0FFF);
    cpu.regs.setBC(0x0001);
    fixture.rom[0x0100] = 0x09; // ADD HL, BC

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x1000), cpu.regs.getHL());
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(true, cpu.regs.f.h);
    try std.testing.expectEqual(false, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.z);

    cpu.regs.setHL(0xFFFF);
    cpu.regs.setDE(0x0001);
    fixture.rom[0x0101] = 0x19; // ADD HL, DE

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0000), cpu.regs.getHL());
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(true, cpu.regs.f.h);
    try std.testing.expectEqual(true, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.z);

    cpu.regs.setHL(0x1234);
    fixture.rom[0x0102] = 0x29; // ADD HL, HL

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles3);
    try std.testing.expectEqual(@as(u16, 0x2468), cpu.regs.getHL());
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(false, cpu.regs.f.h);
    try std.testing.expectEqual(false, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.z);
}

test "Step RLCA works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.a = 0x85; // 10000101
    fixture.rom[0x0100] = 0x07; // RLCA

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x0B), cpu.regs.a); // 00001011
    try std.testing.expectEqual(true, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.z);

    cpu.regs.a = 0x00;
    fixture.rom[0x0101] = 0x07; // RLCA

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x00), cpu.regs.a);
    try std.testing.expectEqual(false, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.z);
}

test "Step RRCA works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.a = 0x85; // 10000101
    fixture.rom[0x0100] = 0x0F; // RRCA

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0xC2), cpu.regs.a); // 11000010
    try std.testing.expectEqual(true, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.z);

    cpu.regs.a = 0x00;
    fixture.rom[0x0101] = 0x0F; // RRCA

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x00), cpu.regs.a);
    try std.testing.expectEqual(false, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.z);
}

test "Step RLA works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.a = 0x85; // 10000101
    cpu.regs.f.c = true;
    fixture.rom[0x0100] = 0x17; // RLA

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x0B), cpu.regs.a); // 00001011
    try std.testing.expectEqual(true, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.z);

    cpu.regs.a = 0x00;
    cpu.regs.f.c = true;
    fixture.rom[0x0101] = 0x17; // RLA

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x01), cpu.regs.a);
    try std.testing.expectEqual(false, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.z);
}

test "Step RRA works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.a = 0x85; // 10000101
    cpu.regs.f.c = true;
    fixture.rom[0x0100] = 0x1F; // RRA

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0xC2), cpu.regs.a); // 11000010
    try std.testing.expectEqual(true, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.z);

    cpu.regs.a = 0x00;
    cpu.regs.f.c = true;
    fixture.rom[0x0101] = 0x1F; // RRA

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x80), cpu.regs.a);
    try std.testing.expectEqual(false, cpu.regs.f.c);
    try std.testing.expectEqual(false, cpu.regs.f.z);
}

test "Step CB BIT works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    // Test BIT 0, A with A = 0x01 (bit 0 set)
    cpu.regs.a = 0x01;
    cpu.regs.f.c = true;
    fixture.rom[0x0100] = 0xCB;
    fixture.rom[0x0101] = 0x47; // BIT 0, A

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(false, cpu.regs.f.z);
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(true, cpu.regs.f.h);
    try std.testing.expectEqual(true, cpu.regs.f.c);

    // Test BIT 0, A with A = 0x00 (bit 0 clear)
    cpu.regs.a = 0x00;
    fixture.rom[0x0102] = 0xCB;
    fixture.rom[0x0103] = 0x47; // BIT 0, A

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0104), cpu.regs.pc);
    try std.testing.expectEqual(true, cpu.regs.f.z);
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(true, cpu.regs.f.h);
    try std.testing.expectEqual(true, cpu.regs.f.c);

    //Test Bit 0, (HL) with (HL) = 0x01 (bit 0 set)
    cpu.regs.setHL(0xC000);
    bus.write(0xC000, 0x01);
    fixture.rom[0x0104] = 0xCB;
    fixture.rom[0x0105] = 0x46; // BIT 0, (HL)

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 12), cycles3);
    try std.testing.expectEqual(@as(u16, 0x0106), cpu.regs.pc);
    try std.testing.expectEqual(false, cpu.regs.f.z);
    try std.testing.expectEqual(false, cpu.regs.f.n);
    try std.testing.expectEqual(true, cpu.regs.f.h);
    try std.testing.expectEqual(true, cpu.regs.f.c);
}

test "Step CB RES works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    // Test RES 0, A with A = 0xFF
    cpu.regs.a = 0xFF;
    fixture.rom[0x0100] = 0xCB;
    fixture.rom[0x0101] = 0x87; // RES 0, A

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0xFE), cpu.regs.a);

    // Test RES 7, (HL) with (HL) = 0xFF
    cpu.regs.setHL(0xC000);
    bus.write(0xC000, 0xFF);
    fixture.rom[0x0102] = 0xCB;
    fixture.rom[0x0103] = 0xBE; // RES 7, (HL)

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 16), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0104), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x7F), bus.read(0xC000));
}

test "Step CB SET works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    // Test SET 0, A with A = 0x00
    cpu.regs.a = 0x00;
    fixture.rom[0x0100] = 0xCB;
    fixture.rom[0x0101] = 0xC7; // SET 0, A

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x01), cpu.regs.a);

    // Test SET 7, (HL) with (HL) = 0x00
    cpu.regs.setHL(0xC000);
    bus.write(0xC000, 0x00);
    fixture.rom[0x0102] = 0xCB;
    fixture.rom[0x0103] = 0xFE; // SET 7, (HL)

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 16), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0104), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x80), bus.read(0xC000));
}

test "Step CB RLC works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    // Test RLC A with A = 0x80
    cpu.regs.a = 0x80;
    fixture.rom[0x0100] = 0xCB;
    fixture.rom[0x0101] = 0x07; // RLC A

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x01), cpu.regs.a);
    try std.testing.expectEqual(true, cpu.regs.f.c);
}

test "Step ALL CB prefixed instructions works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    for (0x00..0x100) |cb_opcode| {
        cpu.regs.pc = 0x0100;
        fixture.rom[0x0100] = 0xCB;
        fixture.rom[0x0101] = @truncate(cb_opcode);

        const cycles_used = cpu.step(bus);
        try std.testing.expect(cycles_used == 8 or cycles_used == 12 or cycles_used == 16);
        try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);

        bus.cycles_used = 0;
    }
}

test "Step INC rr works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.setBC(0x1234);
    fixture.rom[0x0100] = 0x03; // INC BC

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1235), cpu.regs.getBC());
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);

    cpu.regs.setDE(0xFFFF);
    fixture.rom[0x0101] = 0x13; // INC DE

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0000), cpu.regs.getDE());
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 8), cycles2);

    cpu.regs.setHL(0x0000);
    fixture.rom[0x0102] = 0x23; // INC HL

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0001), cpu.regs.getHL());
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 8), cycles3);

    cpu.regs.sp = 0xFFFF;
    fixture.rom[0x0103] = 0x33; // INC SP

    const cycles4 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0000), cpu.regs.sp);
    try std.testing.expectEqual(@as(u16, 0x0104), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 8), cycles4);
}

test "Step DEC rr works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.setBC(0x1234);
    fixture.rom[0x0100] = 0x0B; // DEC BC

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1233), cpu.regs.getBC());
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);

    cpu.regs.setDE(0x0000);
    fixture.rom[0x0101] = 0x1B; // DEC DE

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0xFFFF), cpu.regs.getDE());
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 8), cycles2);

    cpu.regs.setHL(0x0001);
    fixture.rom[0x0102] = 0x2B; // DEC HL

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0000), cpu.regs.getHL());
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 8), cycles3);

    cpu.regs.sp = 0x0000;
    fixture.rom[0x0103] = 0x3B; // DEC SP

    const cycles4 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0xFFFF), cpu.regs.sp);
    try std.testing.expectEqual(@as(u16, 0x0104), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 8), cycles4);
}

test "Step LD (nn), A / LD A, (nn) works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xEA; // LD (nn), A
    fixture.rom[0x0101] = 0x00; // Address low
    fixture.rom[0x0102] = 0xC0; // Address high
    cpu.regs.a = 0x42;

    const cycles1 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 16), cycles1);
    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xC000));
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);

    cpu.regs.a = 0x00;

    fixture.rom[0x0103] = 0xFA; // LD A, (nn)
    fixture.rom[0x0104] = 0x00; // Address low
    fixture.rom[0x0105] = 0xC0; // Address high

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 16), cycles2);
    try std.testing.expectEqual(@as(u8, 0x42), cpu.regs.a);
    try std.testing.expectEqual(@as(u16, 0x0106), cpu.regs.pc);
}

test "Step LDH (n), A / LDH A, (n) works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xE0; // LDH (n), A
    fixture.rom[0x0101] = 0x80; // Offset
    cpu.regs.a = 0x42;

    const cycles1 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 12), cycles1);
    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xFF80));
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);

    cpu.regs.a = 0x00;

    fixture.rom[0x0102] = 0xF0; // LDH A, (n)
    fixture.rom[0x0103] = 0x80; // Offset

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 12), cycles2);
    try std.testing.expectEqual(@as(u8, 0x42), cpu.regs.a);
    try std.testing.expectEqual(@as(u16, 0x0104), cpu.regs.pc);
}

test "Step LD (C), A / LD A, (C) works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xE2; // LD (C), A
    cpu.regs.c = 0x80;
    cpu.regs.a = 0x42;

    const cycles1 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles1);
    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xFF80));
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);

    cpu.regs.a = 0x00;

    fixture.rom[0x0101] = 0xF2; // LD A, (C)

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles2);
    try std.testing.expectEqual(@as(u8, 0x42), cpu.regs.a);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
}

test "Step DI works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xF3; // DI
    cpu.ime = true;

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(false, cpu.ime);
}

test "Step EI works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xFB; // EI
    cpu.ime = false;
    cpu.ime_delay = false;

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles);
    try std.testing.expectEqual(false, cpu.ime);
    try std.testing.expectEqual(true, cpu.ime_delay);

    // Next step should apply the delayed effect
    fixture.rom[0x0101] = 0x00; // NOP
    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(true, cpu.ime);
    try std.testing.expectEqual(false, cpu.ime_delay);
}

test "Step EI followed by DI works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xFB; // EI
    fixture.rom[0x0101] = 0xF3; // DI
    fixture.rom[0x0102] = 0x00; // NOP
    cpu.ime = false;
    cpu.ime_delay = false;

    const cycles1 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles1);
    try std.testing.expectEqual(false, cpu.ime);
    try std.testing.expectEqual(true, cpu.ime_delay);

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles2);
    try std.testing.expectEqual(false, cpu.ime);
    try std.testing.expectEqual(false, cpu.ime_delay);

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 4), cycles3);
    try std.testing.expectEqual(false, cpu.ime);
    try std.testing.expectEqual(false, cpu.ime_delay);
}

test "Step LD (rr), A works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.setBC(0xC000);
    cpu.regs.a = 0x42;
    fixture.rom[0x0100] = 0x02; // LD (BC), A

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xC000));

    cpu.regs.setDE(0xC001);
    fixture.rom[0x0101] = 0x12; // LD (DE), A

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles2);
    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xC001));

    cpu.regs.setHL(0xC002);
    fixture.rom[0x0102] = 0x22; // LD (HL+), A

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles3);
    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xC002));
    try std.testing.expectEqual(@as(u16, 0xC003), cpu.regs.getHL());

    cpu.regs.setHL(0xC004);
    fixture.rom[0x0103] = 0x32; // LD (HL-), A

    const cycles4 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles4);
    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xC004));
    try std.testing.expectEqual(@as(u16, 0xC003), cpu.regs.getHL());
}

test "Step LD (HL+/-), A wrapping works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.setHL(0xFFFF);
    fixture.rom[0x0100] = 0x22; // LD (HL+), A

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u16, 0x0000), cpu.regs.getHL());

    cpu.regs.setHL(0x0000);
    fixture.rom[0x0101] = 0x32; // LD (HL-), A

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles2);
    try std.testing.expectEqual(@as(u16, 0xFFFF), cpu.regs.getHL());
}

test "Step LD A, (rr) works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    bus.write(0xC000, 0x42);
    cpu.regs.setBC(0xC000);
    fixture.rom[0x0100] = 0x0A; // LD A, (BC)

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles);
    try std.testing.expectEqual(@as(u8, 0x42), cpu.regs.a);

    bus.write(0xC001, 0x43);
    cpu.regs.setDE(0xC001);
    fixture.rom[0x0101] = 0x1A; // LD A, (DE)

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles2);
    try std.testing.expectEqual(@as(u8, 0x43), cpu.regs.a);

    bus.write(0xC002, 0x44);
    cpu.regs.setHL(0xC002);
    fixture.rom[0x0102] = 0x2A; // LD A, (HL+)

    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles3);
    try std.testing.expectEqual(@as(u8, 0x44), cpu.regs.a);
    try std.testing.expectEqual(@as(u16, 0xC003), cpu.regs.getHL());

    bus.write(0xC004, 0x45);
    cpu.regs.setHL(0xC004);
    fixture.rom[0x0103] = 0x3A; // LD A, (HL-)

    const cycles4 = cpu.step(bus);
    try std.testing.expectEqual(@as(u8, 8), cycles4);
    try std.testing.expectEqual(@as(u8, 0x45), cpu.regs.a);
    try std.testing.expectEqual(@as(u16, 0xC003), cpu.regs.getHL());
}

test "Step LD rr, nn works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x01; // LD BC, nn
    fixture.rom[0x0101] = 0x34; // low byte of nn
    fixture.rom[0x0102] = 0x12; // high byte of nn

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.getBC());
    try std.testing.expectEqual(@as(u8, 12), cycles);
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);

    cpu.regs.pc = 0x0100;
    fixture.rom[0x0100] = 0x11; // LD DE, nn
    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.getDE());
    try std.testing.expectEqual(@as(u8, 12), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);

    cpu.regs.pc = 0x0100;
    fixture.rom[0x0100] = 0x21; // LD HL, nn
    const cycles3 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.getHL());
    try std.testing.expectEqual(@as(u8, 12), cycles3);
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);

    cpu.regs.pc = 0x0100;
    fixture.rom[0x0100] = 0x31; // LD SP, nn
    const cycles4 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.sp);
    try std.testing.expectEqual(@as(u8, 12), cycles4);
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);
}

test "Step RETI works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.sp = 0xFFFC;
    bus.write16(0xFFFC, 0x1234);

    fixture.rom[0x0100] = 0xD9; // RETI

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 16), cycles);
    try std.testing.expectEqual(@as(u16, 0xFFFE), cpu.regs.sp);
    try std.testing.expectEqual(true, cpu.ime);
}

test "Step PUSH works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.setBC(0x1234);
    fixture.rom[0x0100] = 0xC5; // PUSH BC

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0xFFFC), cpu.regs.sp);
    try std.testing.expectEqual(@as(u8, 16), cycles);
    try std.testing.expectEqual(@as(u8, 0x12), bus.read(0xFFFD));
    try std.testing.expectEqual(@as(u8, 0x34), bus.read(0xFFFC));
}

test "Step POP works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.sp = 0xFFFC;
    bus.write16(0xFFFC, 0x1234);

    fixture.rom[0x0100] = 0xC1; // POP BC

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.getBC());
    try std.testing.expectEqual(@as(u8, 12), cycles);
    try std.testing.expectEqual(@as(u16, 0xFFFE), cpu.regs.sp);
}

test "Step PUSH/POP AF roundtrip works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.setAF(0x12FF);
    fixture.rom[0x0100] = 0xF5; // PUSH AF

    const cycles_push = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0xFFFC), cpu.regs.sp);
    try std.testing.expectEqual(@as(u8, 16), cycles_push);
    try std.testing.expectEqual(@as(u8, 0x12), bus.read(0xFFFD));
    try std.testing.expectEqual(@as(u8, 0xF0), bus.read(0xFFFC));

    fixture.rom[0x0101] = 0xF1; // POP AF
    const cycles_pop = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x12F0), cpu.regs.getAF());
    try std.testing.expectEqual(@as(u8, 12), cycles_pop);
    try std.testing.expectEqual(@as(u16, 0xFFFE), cpu.regs.sp);
}

test "Step RST works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xC7; // RST 00H

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0000), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 16), cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), bus.read16(cpu.regs.sp));

    cpu.regs.pc = 0x0100;
    fixture.rom[0x0100] = 0xFF; // RST 38H
    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0038), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 16), cycles2);
    try std.testing.expectEqual(@as(u16, 0x0101), bus.read16(cpu.regs.sp));
}

test "Step CALL/RET roundtrip works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xCD; // CALL nn
    fixture.rom[0x0101] = 0x34; // low byte of address
    fixture.rom[0x0102] = 0x12; // high byte of address

    const cycles_call = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 24), cycles_call);
    try std.testing.expectEqual(@as(u16, 0x0103), bus.read16(cpu.regs.sp));

    fixture.rom[0x1234] = 0xC9; // RET
    const cycles_ret = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 16), cycles_ret);
    try std.testing.expectEqual(@as(u16, 0xFFFE), cpu.regs.sp);
}

test "Step CALL nn works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xCD; // CALL nn
    fixture.rom[0x0101] = 0x34; // low byte of address
    fixture.rom[0x0102] = 0x12; // high byte of address

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 24), cycles);
    try std.testing.expectEqual(@as(u16, 0x0103), bus.read16(cpu.regs.sp));
}

test "STEP CALL cc, nn works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xC4; // CALL NZ, nn
    fixture.rom[0x0101] = 0x34; // low byte of address
    fixture.rom[0x0102] = 0x12; // high byte of address

    cpu.regs.f.z = false;
    const cycles_taken = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 24), cycles_taken);
    try std.testing.expectEqual(@as(u16, 0x0103), bus.read16(cpu.regs.sp));

    cpu.regs.pc = 0x0100;
    cpu.regs.sp = 0xFFFE;

    cpu.regs.f.z = true;
    const cycles_skipped = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 12), cycles_skipped);
    try std.testing.expectEqual(@as(u16, 0xFFFE), cpu.regs.sp);
}

test "Step RET works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.sp = 0xFFFC;
    bus.write16(0xFFFC, 0x1234);

    fixture.rom[0x0100] = 0xC9; // RET

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 16), cycles);
    try std.testing.expectEqual(@as(u16, 0xFFFE), cpu.regs.sp);
}

test "Step RET cc works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.sp = 0xFFFC;
    bus.write16(0xFFFC, 0x1234);

    fixture.rom[0x0100] = 0xC0; // RET NZ

    cpu.regs.f.z = false;
    const cycles_taken = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 20), cycles_taken);
    try std.testing.expectEqual(@as(u16, 0xFFFE), cpu.regs.sp);

    cpu.regs.pc = 0x0100;
    cpu.regs.sp = 0xFFFC;

    cpu.regs.f.z = true;
    const cycles_skipped = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0101), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 8), cycles_skipped);
    try std.testing.expectEqual(@as(u16, 0xFFFC), cpu.regs.sp);
}

test "Step JP (HL) works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xE9; // JP (HL)
    cpu.regs.setHL(0x1234);

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 4), cycles);
}

test "Step JP cc, nn works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0xC2; // JP NZ, nn
    fixture.rom[0x0101] = 0x34; // low byte of address
    fixture.rom[0x0102] = 0x12; // high byte of address

    cpu.regs.f.z = false;
    const cycles_taken = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 16), cycles_taken);

    cpu.regs.pc = 0x0100;

    cpu.regs.f.z = true;
    const cycles_skipped = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0103), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 12), cycles_skipped);
}

test "Step JR n works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x18; // JR n
    fixture.rom[0x0101] = 0xFE; // n = -2

    const cycles = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0100), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 12), cycles);

    fixture.rom[0x0100] = 0x18; // JR n
    fixture.rom[0x0101] = 0x02; // n = 2

    const cycles2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0104), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 12), cycles2);
}

test "Step JR cc, n works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    fixture.rom[0x0100] = 0x20; // JR NZ, n
    fixture.rom[0x0101] = 0xFE; // n = -2

    cpu.regs.f.z = false;
    const cycles_taken = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0100), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 12), cycles_taken);

    cpu.regs.f.z = true;
    const cycles_skipped = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0102), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 8), cycles_skipped);

    fixture.rom[0x0102] = 0x28; // JR Z, n
    fixture.rom[0x0103] = 0x02; // n = 2

    cpu.regs.f.z = true;
    const cycles_taken2 = cpu.step(bus);
    try std.testing.expectEqual(@as(u16, 0x0106), cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 12), cycles_taken2);
}

test "Push/Pop 16-bit value works" {
    var cpu = Cpu.init();
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    cpu.regs.sp = 0xFFFE;
    cpu.push16(bus, 0x1234);
    try std.testing.expectEqual(@as(u16, 0xFFFC), cpu.regs.sp);
    try std.testing.expectEqual(@as(u8, 0x12), bus.read(0xFFFD));
    try std.testing.expectEqual(@as(u8, 0x34), bus.read(0xFFFC));

    const value = cpu.pop16(bus);
    try std.testing.expectEqual(@as(u16, 0x1234), value);
    try std.testing.expectEqual(@as(u16, 0xFFFE), cpu.regs.sp);
}

test "checkCondition works" {
    var cpu = Cpu.init();
    cpu.regs.f.z = false;
    cpu.regs.f.c = true;

    try std.testing.expectEqual(true, cpu.checkCondition(0)); // NZ
    try std.testing.expectEqual(false, cpu.checkCondition(1)); // Z
    try std.testing.expectEqual(false, cpu.checkCondition(2)); // NC
    try std.testing.expectEqual(true, cpu.checkCondition(3)); // C

    cpu.regs.f.z = true;
    cpu.regs.f.c = true;
    try std.testing.expectEqual(false, cpu.checkCondition(0)); // NZ
    try std.testing.expectEqual(true, cpu.checkCondition(1)); // Z
    try std.testing.expectEqual(false, cpu.checkCondition(2)); // NC
    try std.testing.expectEqual(true, cpu.checkCondition(3)); // C

    cpu.regs.f.z = false;
    cpu.regs.f.c = false;
    try std.testing.expectEqual(true, cpu.checkCondition(0)); // NZ
    try std.testing.expectEqual(false, cpu.checkCondition(1)); // Z
    try std.testing.expectEqual(true, cpu.checkCondition(2)); // NC
    try std.testing.expectEqual(false, cpu.checkCondition(3)); // C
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
