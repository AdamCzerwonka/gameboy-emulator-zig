const std = @import("std");
const Bus = @import("bus.zig");
const Cartridge = @import("cartridge.zig");
const Cpu = @import("cpu.zig");
pub fn main(init: std.process.Init) !void {
    _ = init;
    std.debug.print("gameboy emulator\n", .{});
}

test {
    _ = Bus;
    _ = Cartridge;
    _ = Cpu;
}
