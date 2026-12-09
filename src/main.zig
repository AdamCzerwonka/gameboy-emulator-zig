const std = @import("std");
const Bus = @import("bus.zig");
const Cartridge = @import("cartridge.zig");
const Cpu = @import("cpu.zig");
const GameBoy = @import("gb.zig");
pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) {
        std.debug.print("Usage: {s} <rom_path>\n", .{args[0]});
        return;
    }
    const path = args[1];

    const rom_bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, path, init.gpa, std.Io.Limit.limited(8 * 1024 * 1024));
    defer init.gpa.free(rom_bytes);

    std.debug.print("Loaded ROM: {s} ({d} bytes)\n", .{ path, rom_bytes.len });

    var gb: GameBoy = undefined;
    try gb.init(rom_bytes);

    const cycle_limit: u64 = 1000;

    while (gb.cycles < cycle_limit) {
        const cycles_used = gb.step();
        std.debug.print("Step: {d} cycles used, total cycles: {d}\n", .{ cycles_used, gb.cycles });
    }
}

test {
    _ = Bus;
    _ = Cartridge;
    _ = Cpu;
    _ = GameBoy;
}
