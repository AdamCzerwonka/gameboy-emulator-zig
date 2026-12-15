const std = @import("std");
const Cartridge = @import("cartridge.zig");
const Cpu = @import("cpu.zig");
const Bus = @import("bus.zig");
const Timer = @import("timer.zig");

const GameBoy = @This();

cartridge: Cartridge,
cpu: Cpu,
bus: Bus,

cycles: u64,

pub fn init(self: *GameBoy, rom: []const u8) !void {
    self.cartridge = try Cartridge.init(rom);
    self.bus = Bus.init(&self.cartridge);
    self.cpu = Cpu.init();
    self.cycles = 0;
}

pub fn step(self: *GameBoy) u8 {
    const cycles_used = self.cpu.step(&self.bus);

    const advance_cycles = cycles_used -| self.bus.cycles_used;
    self.bus.cycles_used = 0; // reset for next step

    const overflow = self.bus.timer.tick(advance_cycles);
    if (overflow) {
        self.bus.requestInterrupt(0x04); // Timer interrupt
    }

    self.cycles += @as(u64, cycles_used);
    return cycles_used;
}

test "GameBoy init() works" {
    var fake_rom: [0x8000]u8 = undefined;
    fake_rom = @splat(0);
    Cartridge.fixChecksum(&fake_rom);
    var gb: GameBoy = undefined;
    try gb.init(fake_rom[0..]);
    try std.testing.expectEqual(@as(u64, 0), gb.cycles);
    try std.testing.expectEqual(@as(u16, 0x0100), gb.cpu.regs.pc);
    try std.testing.expectEqual(@as(u16, 0xFFFE), gb.cpu.regs.sp);
}

test "GameBoy step() works" {
    var fake_rom: [0x8000]u8 = undefined;
    fake_rom = @splat(0);
    Cartridge.fixChecksum(&fake_rom);
    var gb: GameBoy = undefined;
    try gb.init(fake_rom[0..]);
    const cycles_used = gb.step();
    try std.testing.expectEqual(@as(u8, 4), cycles_used);
    try std.testing.expectEqual(@as(u64, 4), gb.cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), gb.cpu.regs.pc);
    const cycles_used2 = gb.step();
    try std.testing.expectEqual(@as(u8, 4), cycles_used2);
    try std.testing.expectEqual(@as(u64, 8), gb.cycles);
    try std.testing.expectEqual(@as(u16, 0x0102), gb.cpu.regs.pc);
}

test "GameBoy init() fails with too small ROM" {
    var fake_rom: [0x10]u8 = undefined;
    fake_rom = @splat(0);
    var gb: GameBoy = undefined;
    try std.testing.expectError(Cartridge.CartridgeError.RomSizeTooSmall, gb.init(fake_rom[0..]));
}

test "Timer interrupt works" {
    var fake_rom: [0x8000]u8 = undefined;
    fake_rom = @splat(0);
    Cartridge.fixChecksum(&fake_rom);
    var gb: GameBoy = undefined;
    try gb.init(fake_rom[0..]);
    // Set up the timer to overflow immediately
    gb.bus.write(Timer.TIMA_ADDR, 0xFF); // TIMA
    gb.bus.write(Timer.TAC_ADDR, 0x05); // TAC
    gb.bus.timer.counter = 0x0F; // Set counter so that the next tick will cause an overflow

    gb.bus.cycles_used = 0; // reset cycles used before stepping

    const cycles_used = gb.step();
    try std.testing.expectEqual(@as(u8, 4), cycles_used);
    try std.testing.expectEqual(@as(u64, 4), gb.cycles);
    try std.testing.expectEqual(@as(u16, 0x0101), gb.cpu.regs.pc);
    try std.testing.expectEqual(@as(u8, 0x04), gb.bus.read(0xFF0F) & 0x1F); // IF register should have timer interrupt flag set
}
