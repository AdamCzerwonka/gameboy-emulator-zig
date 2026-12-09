const std = @import("std");
const Cartridge = @import("cartridge.zig");
const TestFixture = @import("test_util.zig").TestFixture;

const Bus = @This();

const ROM_START: u16 = 0x0000;
const ROM_END: u16 = 0x7FFF;
const RAM_START: u16 = 0xA000;
const RAM_END: u16 = 0xBFFF;
const WRAM_START: u16 = 0xC000;
const WRAM_END: u16 = 0xDFFF;
const ECHO_START: u16 = 0xE000;
const ECHO_END: u16 = 0xFDFF;
const HRAM_START: u16 = 0xFF80;
const HRAM_END: u16 = 0xFFFE;
const IO_START: u16 = 0xFF00;
const IO_END: u16 = 0xFF7F;
const IE_ADDR: u16 = 0xFFFF;

wram: [0x2000]u8,
hram: [0x7F]u8,
io: [0x80]u8,
ie: u8,
cartridge: *Cartridge,
serial_out: ?u8,

pub fn init(cartridge: *Cartridge) Bus {
    return .{
        .wram = @splat(0),
        .hram = @splat(0),
        .io = @splat(0),
        .ie = 0,
        .cartridge = cartridge,
        .serial_out = null,
    };
}

pub fn read(self: *const Bus, addr: u16) u8 {
    switch (addr) {
        ROM_START...ROM_END => return self.cartridge.read(addr),
        RAM_START...RAM_END => return self.cartridge.read(addr),
        WRAM_START...WRAM_END => return self.wram[addr - WRAM_START],
        ECHO_START...ECHO_END => return self.wram[addr - ECHO_START],
        HRAM_START...HRAM_END => return self.hram[addr - HRAM_START],
        IO_START...IO_END => return self.io[addr - IO_START],
        IE_ADDR => return self.ie,
        else => return 0xFF,
    }
}

pub fn write(self: *Bus, addr: u16, value: u8) void {
    switch (addr) {
        ROM_START...ROM_END => self.cartridge.write(addr, value),
        RAM_START...RAM_END => self.cartridge.write(addr, value),
        WRAM_START...WRAM_END => self.wram[addr - WRAM_START] = value,
        ECHO_START...ECHO_END => self.wram[addr - ECHO_START] = value,
        HRAM_START...HRAM_END => self.hram[addr - HRAM_START] = value,
        IO_START...IO_END => {
            self.io[addr - IO_START] = value;

            if (addr == 0xFF02 and ((value & 0x80) != 0)) {
                self.serial_out = self.io[0xFF01 - IO_START];
                self.io[0xFF02 - IO_START] = value & 0x7F; // clear bit 7 to indicate transfer complete
            }
        },
        IE_ADDR => self.ie = value,
        else => {},
    }
}

pub fn read16(self: *const Bus, addr: u16) u16 {
    const low = @as(u16, self.read(addr));
    const high = @as(u16, self.read(addr +% 1));
    return (high << 8) | low;
}

pub fn write16(self: *Bus, addr: u16, value: u16) void {
    const low: u8 = @truncate(value);
    const high: u8 = @truncate(value >> 8);
    self.write(addr, low);
    self.write(addr +% 1, high);
}

pub fn takeSerialOut(self: *Bus) ?u8 {
    const out = self.serial_out;
    self.serial_out = null;
    return out;
}

test "takeSerialOut() returns the value and clears it" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xFF01, 'A');
    bus.write(0xFF02, 0x81);
    try std.testing.expectEqual(@as(u8, 'A'), bus.takeSerialOut() orelse @as(u8, 0));
    try std.testing.expectEqual(null, bus.takeSerialOut());
    try std.testing.expectEqual(@as(u8, 0x01), bus.read(0xFF02));
}

test "takeSerialOut() returns null if no transfer has occurred" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    bus.write(0xFF01, 'A');
    bus.write(0xFF02, 0x01);

    try std.testing.expectEqual(null, bus.takeSerialOut());
}

test "takeSerialOut() two transfers returns the correct values" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;

    bus.write(0xFF01, 'A');
    bus.write(0xFF02, 0x81);

    try std.testing.expectEqual(@as(u8, 'A'), bus.takeSerialOut() orelse @as(u8, 0));
    try std.testing.expectEqual(@as(u8, 'A'), bus.read(0xFF01));

    bus.write(0xFF01, 'B');
    bus.write(0xFF02, 0x81);
    try std.testing.expectEqual(@as(u8, 'B'), bus.takeSerialOut() orelse @as(u8, 0));
}

test "Read from cartridge ROM and RAM" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    fixture.rom[0x0000] = 0x12;
    fixture.rom[0x7FFF] = 0x34;
    try std.testing.expectEqual(@as(u8, 0x12), bus.read(0x0000));
    try std.testing.expectEqual(@as(u8, 0x34), bus.read(0x7FFF));
    try std.testing.expectEqual(@as(u8, 0xFF), bus.read(0xA000));
    try std.testing.expectEqual(@as(u8, 0xFF), bus.read(0xBFFF));
}

test "Write and read 16-bit value" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write16(0xC000, 0x1234);
    try std.testing.expectEqual(@as(u16, 0x1234), bus.read16(0xC000));
    try std.testing.expectEqual(@as(u8, 0x34), bus.read(0xC000));
    try std.testing.expectEqual(@as(u8, 0x12), bus.read(0xC001));
}

test "Read 16-bit value from last address" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    fixture.rom[0x0000] = 0xCD; // read16 wraps around to 0x0000 for the high byte
    bus.write(IE_ADDR, 0xAB);
    try std.testing.expectEqual(@as(u16, 0xCDAB), bus.read16(0xFFFF));
}

test "WRAM read/write" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xC000, 0x42);
    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xC000));
}

test "ECHO RAM read" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xC000, 0x42);
    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xE000));
}

test "ECHO RAM write" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xE000, 0x42);
    try std.testing.expectEqual(@as(u8, 0x42), bus.read(0xC000));
}

test "HRAM read/write" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xFF80, 0x99);
    try std.testing.expectEqual(@as(u8, 0x99), bus.read(0xFF80));
}

test "IE register read/write" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xFFFF, 0x77);
    try std.testing.expectEqual(@as(u8, 0x77), bus.read(0xFFFF));
}

test "unmapped address read returns 0xFF" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    try std.testing.expectEqual(@as(u8, 0xFF), bus.read(0x8000));
    try std.testing.expectEqual(@as(u8, 0xFF), bus.read(0xFE00));
}

test "WRAM boundaries" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xC000, 0x11);
    bus.write(0xDFFF, 0x22);
    try std.testing.expectEqual(@as(u8, 0x11), bus.read(0xC000));
    try std.testing.expectEqual(@as(u8, 0x22), bus.read(0xDFFF));
}

test "WRAM does not leak into neighbouring regions" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xBFFF, 0x55); // just below WRAM (cartridge RAM, unmapped for now)
    try std.testing.expectEqual(@as(u8, 0xFF), bus.read(0xBFFF));
    try std.testing.expectEqual(@as(u8, 0x00), bus.read(0xC000));
}

test "ECHO RAM boundaries mirror WRAM" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xC000, 0x11);
    bus.write(0xDDFF, 0x22); // last WRAM byte that has an echo
    try std.testing.expectEqual(@as(u8, 0x11), bus.read(0xE000));
    try std.testing.expectEqual(@as(u8, 0x22), bus.read(0xFDFF));

    bus.write(0xFDFF, 0x33);
    try std.testing.expectEqual(@as(u8, 0x33), bus.read(0xDDFF));
}

test "ECHO RAM end does not touch the last WRAM bytes or OAM" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xDE00, 0x44); // WRAM bytes with no echo counterpart
    bus.write(0xFDFF, 0x33);
    try std.testing.expectEqual(@as(u8, 0x44), bus.read(0xDE00));
    try std.testing.expectEqual(@as(u8, 0xFF), bus.read(0xFE00));
}

test "unusable region ignores writes and reads 0xFF" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xFEA0, 0x12);
    bus.write(0xFEFF, 0x34);
    try std.testing.expectEqual(@as(u8, 0xFF), bus.read(0xFEA0));
    try std.testing.expectEqual(@as(u8, 0xFF), bus.read(0xFEFF));
}

test "IO boundaries" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xFF00, 0x11);
    bus.write(0xFF7F, 0x22);
    try std.testing.expectEqual(@as(u8, 0x11), bus.read(0xFF00));
    try std.testing.expectEqual(@as(u8, 0x22), bus.read(0xFF7F));
}

test "HRAM boundaries" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xFF80, 0x11);
    bus.write(0xFFFE, 0x22);
    try std.testing.expectEqual(@as(u8, 0x11), bus.read(0xFF80));
    try std.testing.expectEqual(@as(u8, 0x22), bus.read(0xFFFE));
}

test "IO and HRAM are separate storage" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xFF7F, 0xAA);
    bus.write(0xFF80, 0xBB);
    try std.testing.expectEqual(@as(u8, 0xAA), bus.read(0xFF7F));
    try std.testing.expectEqual(@as(u8, 0xBB), bus.read(0xFF80));
}

test "HRAM end does not overwrite IE" {
    var fixture: TestFixture = undefined;
    try fixture.setup();
    const bus = &fixture.bus;
    bus.write(0xFFFF, 0x1F);
    bus.write(0xFFFE, 0x22);
    try std.testing.expectEqual(@as(u8, 0x1F), bus.read(0xFFFF));
    try std.testing.expectEqual(@as(u8, 0x22), bus.read(0xFFFE));
}
