const std = @import("std");

const Cartridge = @This();

pub const CartridgeError = error{ RomSizeTooSmall, UnsupportedCartridgeType, InvalidChecksum, InvalidRomSize };

const ROM_START: u16 = 0x0000;
const ROM_END: u16 = 0x7FFF;
const RAM_START: u16 = 0xA000;
const RAM_END: u16 = 0xBFFF;

const MIN_ROM_SIZE: u16 = 0x150;
const NINTENDO_LOGO_START: u16 = 0x0104;
const NINTENDO_LOGO_END: u16 = 0x0134;
const TITLE_START: u16 = 0x0134;
const TITLE_END: u16 = 0x0144;
const CARTRIDGE_TYPE_ADDR: u16 = 0x0147;
const ROM_SIZE_ADDR: u16 = 0x0148;
const RAM_SIZE_ADDR: u16 = 0x0149;
const CHECKSUM_ADDR: u16 = 0x014D;
// The header checksum covers 0x0134..=0x014C (title through version number).
const CHECKSUM_RANGE_START: u16 = 0x0134;
const CHECKSUM_RANGE_END: u16 = 0x014D;

const ROM_BANK_SELECT_START: u16 = 0x2000;
const ROM_BANK_SELECT_END: u16 = 0x3FFF;

rom: []const u8,

// Cartridge header
nintendo_logo: []const u8,
cartridge_type: u8,
rom_size_code: u8,
ram_size_code: u8,
checksum: u8,

rom_bank: u8,
bank_count: usize,

pub fn init(rom: []const u8) !Cartridge {
    if (rom.len < MIN_ROM_SIZE) {
        return CartridgeError.RomSizeTooSmall;
    }

    const cartridge: Cartridge = .{
        .rom = rom,
        .nintendo_logo = rom[NINTENDO_LOGO_START..NINTENDO_LOGO_END],
        .cartridge_type = rom[CARTRIDGE_TYPE_ADDR],
        .rom_size_code = rom[ROM_SIZE_ADDR],
        .ram_size_code = rom[RAM_SIZE_ADDR],
        .checksum = rom[CHECKSUM_ADDR],
        .rom_bank = 1,
        .bank_count = rom.len / 0x4000, // Each bank is 16 KB
    };

    const supported = cartridge.cartridge_type == 0x00 or (cartridge.cartridge_type == 0x01 and cartridge.ram_size_code == 0x00);

    if (!supported) {
        return CartridgeError.UnsupportedCartridgeType;
    }

    if (cartridge.cartridge_type == 0x01) {
        if (rom.len % 0x4000 != 0x00) {
            return CartridgeError.InvalidRomSize;
        }
    }

    if (cartridge.checksum != calculateChecksum(rom)) {
        return CartridgeError.InvalidChecksum;
    }

    return cartridge;
}

fn calculateChecksum(rom: []const u8) u8 {
    var checksum: u8 = 0;
    for (rom[CHECKSUM_RANGE_START..CHECKSUM_RANGE_END]) |byte| {
        checksum = checksum -% byte -% 1;
    }
    return checksum;
}

pub fn title(self: *const Cartridge) []const u8 {
    const title_slice = self.rom[TITLE_START..TITLE_END];
    const index_of_first_zero = std.mem.findScalar(u8, title_slice, 0) orelse title_slice.len;

    return title_slice[0..index_of_first_zero];
}

pub fn read(self: *const Cartridge, addr: u16) u8 {
    switch (addr) {
        ROM_START...ROM_END => {
            if (self.cartridge_type == 0x01) {
                if (addr >= 0x4000 and addr <= 0x7FFF) {
                    const bank = self.rom_bank % self.bank_count;
                    const banked_addr = bank * 0x4000 + (addr - 0x4000);
                    if (banked_addr < self.rom.len) {
                        return self.rom[banked_addr];
                    } else {
                        return 0xFF;
                    }
                }
            }

            if (addr < self.rom.len) {
                return self.rom[addr];
            }

            return 0xFF;
        },
        RAM_START...RAM_END => return 0xFF, // Cartridge RAM is not implemented
        else => return 0xFF,
    }
}

pub fn write(self: *Cartridge, addr: u16, value: u8) void {
    switch (addr) {
        ROM_START...ROM_END => {
            if (self.cartridge_type == 0x01) {
                if (addr >= ROM_BANK_SELECT_START and addr <= ROM_BANK_SELECT_END) {
                    const new_bank = value & 0x1F;

                    if (new_bank == 0) {
                        self.rom_bank = 1;
                    } else {
                        self.rom_bank = new_bank;
                    }
                }
            }
        },
        RAM_START...RAM_END => {}, // Cartridge RAM is not implemented
        else => {},
    }
}

/// Test helper: stores the correct header checksum in `rom`.
/// Call it after setting the other header bytes and before `Cartridge.init`.
pub fn fixChecksum(rom: []u8) void {
    rom[CHECKSUM_ADDR] = calculateChecksum(rom);
}

test "Banked ROM read returns correct bytes" {
    var rom: [0x4000 * 5]u8 = @splat(0);

    rom[CARTRIDGE_TYPE_ADDR] = 0x01; // MBC1

    rom[0x0000] = 0x12;
    // rom bank 1
    rom[0x4000] = 0x34;
    // rom bank 2
    rom[0x8000] = 0x35;
    // rom bank 3
    rom[0xC000] = 0x36;
    // rom bank 4
    rom[0x10000] = 0x37;

    fixChecksum(&rom);
    var cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqual(@as(u8, 0x12), cartridge.read(0x0000));
    try std.testing.expectEqual(@as(u8, 0x34), cartridge.read(0x4000));

    // Switch to bank 2
    cartridge.write(ROM_BANK_SELECT_START, 2);
    try std.testing.expectEqual(@as(u8, 0x35), cartridge.read(0x4000)); // Bank 2 should return 0x35

    cartridge.write(ROM_BANK_SELECT_START, 3);
    try std.testing.expectEqual(@as(u8, 0x36), cartridge.read(0x4000)); // Bank 3 should return 0x36

    cartridge.write(ROM_BANK_SELECT_START, 4);
    try std.testing.expectEqual(@as(u8, 0x37), cartridge.read(0x4000)); // Bank 4 should return 0x37
}

test "Banked ROM wraparound works correctly" {
    var rom: [0x4000 * 4]u8 = @splat(0);

    rom[CARTRIDGE_TYPE_ADDR] = 0x01; // MBC1

    rom[0x0000] = 0x12;
    // rom bank 1
    rom[0x4000] = 0x34;
    // rom bank 2
    rom[0x8000] = 0x35;
    // rom bank 3
    rom[0xC000] = 0x36;

    fixChecksum(&rom);
    var cartridge = try Cartridge.init(rom[0..]);

    cartridge.write(ROM_BANK_SELECT_START, 5);
    try std.testing.expectEqual(@as(u8, 0x34), cartridge.read(0x4000)); // Bank 5 wraps around to bank 1 and should return 0x34

    cartridge.write(ROM_BANK_SELECT_START, 4);
    try std.testing.expectEqual(@as(u8, 0x12), cartridge.read(0x4000)); // Bank 4 should return 0x12
}

test "Type 0x00 ROM ignores bank write" {
    var rom: [0x4000 * 2]u8 = @splat(0);

    rom[CARTRIDGE_TYPE_ADDR] = 0x00; // ROM only

    rom[0x0000] = 0x12;
    // rom bank 1
    rom[0x4000] = 0x34;

    fixChecksum(&rom);
    var cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqual(@as(u8, 0x12), cartridge.read(0x0000));
    try std.testing.expectEqual(@as(u8, 0x34), cartridge.read(0x4000));

    // Attempt to switch banks (should be ignored)
    cartridge.write(ROM_BANK_SELECT_START, 1);
    try std.testing.expectEqual(@as(u8, 0x34), cartridge.read(0x4000)); // Should still return 0x34
}

test "ROM read first and last bytes" {
    var rom: [0x8000]u8 = @splat(0);
    rom[0x0000] = 0x12;
    rom[0x7FFF] = 0x34;
    fixChecksum(&rom);
    const cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqual(@as(u8, 0x12), cartridge.read(0x0000));
    try std.testing.expectEqual(@as(u8, 0x34), cartridge.read(0x7FFF));
}

test "ROM read data from header" {
    var rom: [MIN_ROM_SIZE]u8 = @splat(0);
    rom[ROM_SIZE_ADDR] = 0x42;
    rom[RAM_SIZE_ADDR] = 0x43;
    fixChecksum(&rom);
    const cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqual(@as(u8, 0x42), cartridge.read(ROM_SIZE_ADDR));
    try std.testing.expectEqual(@as(u8, 0x43), cartridge.read(RAM_SIZE_ADDR));
}

test "ROM read past end returns 0xFF" {
    var rom: [0x150]u8 = @splat(0);
    fixChecksum(&rom);
    const cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqual(@as(u8, 0xFF), cartridge.read(0x200));
    try std.testing.expectEqual(@as(u8, 0xFF), cartridge.read(0x150));
}

test "ROM read from RAM returns 0xFF" {
    var rom: [0x150]u8 = @splat(0);
    fixChecksum(&rom);
    const cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqual(@as(u8, 0xFF), cartridge.read(0xA000));
    try std.testing.expectEqual(@as(u8, 0xFF), cartridge.read(0xBFFF));
}

test "ROM read from invalid address returns 0xFF" {
    var rom: [0x150]u8 = @splat(0);
    fixChecksum(&rom);
    const cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqual(@as(u8, 0xFF), cartridge.read(0xC000));
}

test "ROM write does nothing" {
    var rom: [0x8000]u8 = @splat(0);
    fixChecksum(&rom);
    var cartridge = try Cartridge.init(rom[0..]);
    cartridge.write(0x0000, 0x42);
    cartridge.write(0x7FFF, 0x43);
    cartridge.write(0xA000, 0x44);
    try std.testing.expectEqual(@as(u8, 0x00), cartridge.read(0x0000));
    try std.testing.expectEqual(@as(u8, 0x00), cartridge.read(0x7FFF));
    try std.testing.expectEqual(@as(u8, 0xFF), cartridge.read(0xA000));
}

test "ROM size must be at least 0x150 bytes" {
    const rom: [0x100]u8 = @splat(0);
    const result = Cartridge.init(rom[0..]);
    try std.testing.expectError(CartridgeError.RomSizeTooSmall, result);
}

test "ROM header fields are correctly initialized" {
    var rom: [MIN_ROM_SIZE]u8 = @splat(0);
    rom[ROM_SIZE_ADDR] = 0x42;
    rom[RAM_SIZE_ADDR] = 0x43;
    fixChecksum(&rom);
    const cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqual(0x30, cartridge.nintendo_logo.len);
    try std.testing.expectEqual(0x00, cartridge.cartridge_type);
    try std.testing.expectEqual(0x42, cartridge.rom_size_code);
    try std.testing.expectEqual(0x43, cartridge.ram_size_code);
    try std.testing.expectEqual(calculateChecksum(&rom), cartridge.checksum);
}

test "Unsupported cartridge type returns error" {
    var rom: [0x4000]u8 = @splat(0);
    rom[CARTRIDGE_TYPE_ADDR] = 0x02; // Set cartridge type to unsupported value
    fixChecksum(&rom);
    const result = Cartridge.init(rom[0..]);
    try std.testing.expectError(CartridgeError.UnsupportedCartridgeType, result);

    rom[CARTRIDGE_TYPE_ADDR] = 0x01; // Set cartridge type to supported value
    rom[ROM_SIZE_ADDR] = 0x00; // Set ROM size code to supported value
    rom[RAM_SIZE_ADDR] = 0x01; // Set RAM size code to unsupported value
    fixChecksum(&rom);
    const result3 = Cartridge.init(rom[0..]);
    try std.testing.expectError(CartridgeError.UnsupportedCartridgeType, result3);

    rom[CARTRIDGE_TYPE_ADDR] = 0x01; // Set cartridge type to supported value
    rom[ROM_SIZE_ADDR] = 0x00; // Set ROM size code to supported value
    rom[RAM_SIZE_ADDR] = 0x00; // Set RAM size code to supported value
    fixChecksum(&rom);
    const cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqual(@as(u8, 0x01), cartridge.cartridge_type);
    try std.testing.expectEqual(@as(u8, 0x00), cartridge.rom_size_code);
    try std.testing.expectEqual(@as(u8, 0x00), cartridge.ram_size_code);
}

test "Invalid checksum returns error" {
    var rom: [MIN_ROM_SIZE]u8 = @splat(0);
    fixChecksum(&rom);
    rom[TITLE_START] = 'X'; // change a header byte after the checksum was stored
    const result = Cartridge.init(rom[0..]);
    try std.testing.expectError(CartridgeError.InvalidChecksum, result);
}

test "Title is correctly extracted from ROM" {
    var rom: [MIN_ROM_SIZE]u8 = @splat(0);
    const title_string = "TESTGAME";
    @memcpy(rom[TITLE_START..][0..title_string.len], title_string);
    fixChecksum(&rom);
    const cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqualStrings("TESTGAME", cartridge.title());
}

test "Title is correctly extracted when is full 16 bytes" {
    var rom: [MIN_ROM_SIZE]u8 = @splat(0);
    const title_string = "FULLTITLE1234567";
    try std.testing.expectEqual(16, title_string.len);
    @memcpy(rom[TITLE_START..][0..title_string.len], title_string);
    fixChecksum(&rom);
    const cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqualStrings("FULLTITLE1234567", cartridge.title());
}

test "Title is correctly extracted when is only zero bytes" {
    var rom: [MIN_ROM_SIZE]u8 = @splat(0);
    fixChecksum(&rom);
    const cartridge = try Cartridge.init(rom[0..]);
    try std.testing.expectEqualStrings("", cartridge.title());
}
