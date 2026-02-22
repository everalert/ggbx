const std = @import("std");

const Processor = @import("gb_processor.zig");
const Memory = @import("gb_memory.zig");
const PPU = @import("gb_ppu.zig");

const BOOT = @embedFile("boot-dmg0");
var WRAM = std.mem.zeroes([0x2000]u8);
var VRAM = std.mem.zeroes([0x2000]u8);
var OAM = std.mem.zeroes([0xA0]u8);
var ROM = std.mem.zeroes([0x4000]u8);

pub fn main() !void {
    var ppu: PPU = .init(&VRAM, &OAM, &PPU.VTable.NullVtbl);
    var mem: Memory.StandardMemory = .init(&ROM, &WRAM, &ppu, BOOT);
    var cpu: Processor = .init(&mem.memory, &ppu);

    //while (cpu.PC < 256) try cpu.tick();
    //std.log.debug("T{d:0>8}  {f}  LY:{d}", .{ cpu.ClockCycle, cpu, cpu.memory.read(0xFF44) });

    // debugging setup
    // 70224 t-cycles per screen refresh
    // 4194304 t-cycles per second
    // = 59.7275005696 FPS
    while (cpu.PC < 256 and cpu.ClockCycle < 4194304 * 6) try cpu.tick();
    std.log.debug("T{d:0>8}  {f}  LY:{d}", .{ cpu.ClockCycle, cpu, cpu.memory.read(0xFF44) });
}

test {
    _ = @import("gb_instruction.zig");
    _ = @import("gb_processor.zig");
    _ = @import("gb_memory.zig");
    _ = @import("gb_ppu.zig");

    _ = @import("gb_test_singlestep.zig");
}
