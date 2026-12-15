const std = @import("std");
const Bus = @import("bus.zig");
const Cartridge = @import("cartridge.zig");
const Cpu = @import("cpu.zig");
const GameBoy = @import("gb.zig");
const Timer = @import("timer.zig");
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

    const cycle_limit: u64 = 100_000_000;

    var serial_buffer: [512]u8 = undefined;
    var serial_len: usize = 0;

    while (gb.cycles < cycle_limit) {
        _ = gb.step();

        const char = gb.bus.takeSerialOut();
        if (char) |c| {
            std.debug.print("{c}", .{c});
            if (serial_len < serial_buffer.len) {
                serial_buffer[serial_len] = c;
                serial_len += 1;
            }
            // check if buffer contains eiter "Passed" or "Failed"
            if (std.mem.find(u8, serial_buffer[0..serial_len], "Passed") != null or std.mem.find(u8, serial_buffer[0..serial_len], "Failed") != null) {
                std.debug.print("\nTest result: {s}, after {d} cycles\n", .{ serial_buffer[0..serial_len], gb.cycles });
                break;
            }
        }
    }
}

test {
    _ = Bus;
    _ = Cartridge;
    _ = Cpu;
    _ = GameBoy;
    _ = Timer;
}
