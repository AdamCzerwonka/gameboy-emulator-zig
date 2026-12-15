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

A Game Boy (DMG) emulator in early stage — CPU (with interrupt dispatch and HALT), bus, cartridge and timer exist; there is no PPU, joypad, or audio yet.

- `gb.zig` (`GameBoy`): owns `Cartridge`, `Cpu`, `Bus` and a cycle counter. `step()` runs one CPU instruction and returns its T-cycles. The bus ticks the timer during each memory access (see `bus.zig`), so `step()` only ticks the timer for the remainder (`cycles_used -| bus.cycles_used`, saturating) — internal cycles not caused by a bus access — then resets `bus.cycles_used`. `Bus` holds a pointer to the `Cartridge`, so a `GameBoy` must be initialized in place (`var gb: GameBoy = undefined; try gb.init(rom)`) and never moved/copied.
- `cpu.zig`: `step` fetches an opcode, dispatches via a big `switch` in `executeOpcode` (opcode-group patterns decode register indices from opcode bits, e.g. `LD r1, r2`), with `executeCbOpcode` for 0xCB-prefixed ops. Each handler returns its cycle cost directly. EI uses `ime_delay` to enable IME after the following instruction. At the start of `step`, pending interrupts (`IF & IE`) wake a halted CPU and, if IME is set, dispatch the lowest-numbered one (clear IF bit, push PC, jump to `0x40 + 8*n`, 20 cycles). While halted with nothing pending, `step` returns 4 cycles. The HALT bug (HALT with IME off and an interrupt already pending) is still a TODO. STOP (0x10) consumes its operand byte and resets the timer's internal counter (DIV); it doesn't otherwise stop the CPU.
- `alu.zig` / `shifts.zig`: pure flag-aware arithmetic/logic and rotate/shift helpers that take `*Flags` (from `registers.zig`) and are called by the CPU. `registers.zig` defines the register file and flags.
- `timer.zig` (`Timer`): DIV/TIMA/TMA/TAC driven by a 16-bit internal counter; TIMA increments on falling edges of the selected counter bit (so DIV/TAC writes can also trigger an increment). `tick(cycles)` and `write(...)` return `true` on TIMA overflow, which the caller turns into a timer interrupt (`requestInterrupt(0x04)`).
- `bus.zig`: memory map (ROM/cart RAM → `Cartridge`, WRAM with echo, HRAM, a flat 0x80-byte `io` array, IE). `0xFF04–0xFF07` are routed to `Timer`, and `0xFF0F` (IF) is a dedicated `if_reg` (upper 3 bits read as 1). Every `read`/`write` calls `advance(4)`, which adds to `cycles_used` and ticks the timer, requesting the timer interrupt on overflow. Helpers `requestInterrupt`, `clearInterrupt`, `pendingInterrupts` manage IF/IE. Anything else (VRAM, OAM, unusable) currently reads 0xFF and ignores writes. Serial output is captured: writing 0x81 to `0xFF02` latches the byte from `0xFF01` into `serial_out`, consumed via `takeSerialOut()`.
- `cartridge.zig`: header parsing/validation (logo, checksum) and supported types: ROM-only (0x00) and MBC1 (0x01) with no cart RAM. MBC1 support is ROM banking only: writes to `0x2000–0x3FFF` select the bank (low 5 bits, 0 → 1), and reads of `0x4000–0x7FFF` use `rom_bank % bank_count`. There's no RAM banking, mode select or upper bank bits. MBC1 ROM length must be a multiple of 16 KB (`InvalidRomSize` otherwise). `fixChecksum` is a helper for building fake ROMs in tests.
- `main.zig`: loads a ROM from argv, runs up to 500M cycles, echoes serial output, and stops when it sees "Passed" or "Failed" — this is how Blargg test ROMs are used to validate the CPU.

## Testing conventions

Tests live inline in each source file. Anything needing a bus uses `TestFixture` from `test_util.zig` (a zeroed 32 KB ROM with a valid header checksum; declare as `undefined` then `try fixture.setup()` — it must not be moved after setup).
