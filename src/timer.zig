const std = @import("std");

const Timer = @This();

pub const DIV_ADDR: u16 = 0xFF04;
pub const TIMA_ADDR: u16 = 0xFF05;
pub const TMA_ADDR: u16 = 0xFF06;
pub const TAC_ADDR: u16 = 0xFF07;

counter: u16,
tima: u8,
tma: u8,
tac: u8,

pub fn init() Timer {
    return Timer{
        .counter = 0,
        .tima = 0,
        .tma = 0,
        .tac = 0,
    };
}

pub fn tick(self: *Timer, cycles: u8) bool {
    var overflow: bool = false;

    for (0..cycles) |_| {
        const prev_signal = signal(self);
        self.counter +%= 1;
        const new_signal = signal(self);

        if (prev_signal and !new_signal) {
            if (incrementTIMA(self)) {
                overflow = true;
            }
        }
    }
    return overflow;
}

pub fn read(self: *const Timer, addr: u16) u8 {
    switch (addr) {
        DIV_ADDR => return @truncate(self.counter >> 8),
        TIMA_ADDR => return self.tima,
        TMA_ADDR => return self.tma,
        TAC_ADDR => return self.tac | 0xF8, // upper 5 bits are always 1
        else => unreachable,
    }
}

pub fn write(self: *Timer, addr: u16, value: u8) bool {
    const prev_signal = signal(self);
    switch (addr) {
        DIV_ADDR => self.counter = 0,
        TIMA_ADDR => self.tima = value,
        TMA_ADDR => self.tma = value,
        TAC_ADDR => self.tac = value & 0x7, // only lower 3 bits are writable
        else => unreachable,
    }
    const new_signal = signal(self);

    if (prev_signal and !new_signal) {
        if (incrementTIMA(self)) {
            return true;
        }
    }
    return false;
}

fn signal(self: *const Timer) bool {
    const tac_speed: u8 = self.tac & 0x3;
    const tac_enable: bool = (self.tac & 0x4) != 0;

    const watched_bit: u4 = switch (tac_speed) {
        0 => 9,
        1 => 3,
        2 => 5,
        3 => 7,
        else => unreachable,
    };

    const watched_bit_mask: u16 = @as(u16, 1) << watched_bit;

    return tac_enable and (self.counter & watched_bit_mask) != 0;
}

fn incrementTIMA(self: *Timer) bool {
    if (self.tima == 0xFF) {
        self.tima = self.tma;
        return true;
    } else {
        self.tima += 1;
    }
    return false;
}

test "Basic timer functionality" {
    var timer = Timer.init();

    timer.tac = 0x05; // enable timer, clock select 01 (262144 Hz)

    const overflow = timer.tick(15);

    try std.testing.expectEqual(false, overflow);
    try std.testing.expectEqual(0, timer.tima);

    const overflow2 = timer.tick(1);

    try std.testing.expectEqual(false, overflow2);
    try std.testing.expectEqual(1, timer.tima);
}

test "Tac disabled" {
    var timer = Timer.init();

    timer.tac = 0x01; // disable timer

    const overflow = timer.tick(100);

    try std.testing.expectEqual(false, overflow);
    try std.testing.expectEqual(0, timer.tima);
}

test "Timer read/write" {
    var timer = Timer.init();

    _ = timer.write(TIMA_ADDR, 0x12);
    try std.testing.expectEqual(0x12, timer.read(TIMA_ADDR));

    _ = timer.write(TMA_ADDR, 0x34);
    try std.testing.expectEqual(0x34, timer.read(TMA_ADDR));

    _ = timer.write(TAC_ADDR, 0x56);
    try std.testing.expectEqual(0xFE, timer.read(TAC_ADDR));

    timer.counter = 0xABCD;
    try std.testing.expectEqual(0xAB, timer.read(DIV_ADDR));

    _ = timer.write(DIV_ADDR, 0x12);
    try std.testing.expectEqual(0, timer.counter);
}

test "DIV works correctly" {
    var timer = Timer.init();

    const overflow1 = timer.tick(255);
    try std.testing.expectEqual(false, overflow1);
    try std.testing.expectEqual(0x00, timer.read(DIV_ADDR));

    const overflow2 = timer.tick(1);
    try std.testing.expectEqual(false, overflow2);
    try std.testing.expectEqual(0x01, timer.read(DIV_ADDR));
}

test "TIMA overflow" {
    var timer = Timer.init();

    timer.tac = 0x05; // enable timer, clock select 01 (262144 Hz)
    timer.tma = 0x42; // set TMA to 0x42

    // tick until TIMA overflows
    for (0..255) |_| {
        const overflow = timer.tick(16);
        try std.testing.expectEqual(false, overflow);
    }

    try std.testing.expectEqual(0xFF, timer.read(TIMA_ADDR));

    const prev_counter = timer.counter;

    const overflow = timer.tick(20); // this should cause TIMA to overflow and reload from TMA

    try std.testing.expectEqual(true, overflow);
    try std.testing.expectEqual(0x42, timer.read(TIMA_ADDR));
    try std.testing.expectEqual(prev_counter + 20, timer.counter);
}
