# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

Zig 0.17.1 (`minimum_zig_version` in `build.zig.zon`; note the new `std.Io` / `std.process.Init` APIs used in `main.zig`).

- Build: `zig build`
- Run a ROM: `zig build run -- roms/cpu_instrs/individual/01-special.gb`
- All tests: `zig build test`
- Single file's tests are only reachable via `src/main.zig`'s `test { _ = ... }` block, so a new module with tests must be added there. Filter by name: `zig build test -- --test-filter "<substring>"` (if the filter isn't forwarded, use `zig test src/main.zig --test-filter "<substring>"`).

`roms/` is gitignored; it holds Blargg's test ROMs (cpu_instrs, instr_timing, mem_timing, etc.).

## Architecture

A Game Boy (DMG) emulator in early stage — CPU, bus and cartridge exist; there is no PPU, timer, interrupt dispatch, joypad, or audio yet.

- `gb.zig` (`GameBoy`): owns `Cartridge`, `Cpu`, `Bus` and a cycle counter. `step()` runs one CPU instruction and returns its T-cycles. `Bus` holds a pointer to the `Cartridge`, so a `GameBoy` must be initialized in place (`var gb: GameBoy = undefined; try gb.init(rom)`) and never moved/copied.
- `cpu.zig`: `step` fetches an opcode, dispatches via a big `switch` in `executeOpcode` (opcode-group patterns decode register indices from opcode bits, e.g. `LD r1, r2`), with `executeCbOpcode` for 0xCB-prefixed ops. Each handler returns its cycle cost directly. EI uses `ime_delay` to enable IME after the following instruction. HALT is still a TODO.
- `alu.zig` / `shifts.zig`: pure flag-aware arithmetic/logic and rotate/shift helpers that take `*Flags` (from `registers.zig`) and are called by the CPU. `registers.zig` defines the register file and flags.
- `bus.zig`: memory map (ROM/cart RAM → `Cartridge`, WRAM with echo, HRAM, a flat 0x80-byte `io` array, IE). Anything else (VRAM, OAM, unusable) currently reads 0xFF and ignores writes. Serial output is captured: writing 0x81 to `0xFF02` latches the byte from `0xFF01` into `serial_out`, consumed via `takeSerialOut()`.
- `cartridge.zig`: header parsing/validation (logo, checksum); `fixChecksum` is a helper for building fake ROMs in tests.
- `main.zig`: loads a ROM from argv, runs up to 100M cycles, echoes serial output, and stops when it sees "Passed" or "Failed" — this is how Blargg test ROMs are used to validate the CPU.

## Testing conventions

Tests live inline in each source file. Anything needing a bus uses `TestFixture` from `test_util.zig` (a zeroed 32 KB ROM with a valid header checksum; declare as `undefined` then `try fixture.setup()` — it must not be moved after setup).
