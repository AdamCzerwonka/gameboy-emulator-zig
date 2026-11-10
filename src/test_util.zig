const Cartridge = @import("cartridge.zig");
const Bus = @import("bus.zig");

/// Test fixture: owns a zeroed 32 KB ROM, the cartridge parsed from it and the bus.
/// `Bus` points at `cartridge`, which points into `rom`, so the fixture must not be
/// moved or copied after `setup`. Declare it as `undefined` and initialise it in place:
///
///     var fixture: TestFixture = undefined;
///     try fixture.setup();
///     const bus = &fixture.bus;
pub const TestFixture = struct {
    rom: [0x8000]u8,
    cartridge: Cartridge,
    bus: Bus,

    pub fn setup(self: *TestFixture) !void {
        self.rom = @splat(0);
        Cartridge.fixChecksum(&self.rom);
        self.cartridge = try Cartridge.init(self.rom[0..]);
        self.bus = Bus.init(&self.cartridge);
    }
};
