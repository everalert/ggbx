const std = @import("std");

const Processor = @import("gb_processor.zig");
const Memory = @import("gb_memory.zig");
const PPU = @import("gb_ppu.zig");

const BOOT = @embedFile("boot-dmg0");
var WRAM = std.mem.zeroes([0x2000]u8);
var VRAM = std.mem.zeroes([0x2000]u8);
var ROM = std.mem.zeroes([0x4000]u8);

pub fn main() !void {
    var ppu: PPU = .init(&VRAM, &PPU.VTable.NullVtbl);
    var mem: Memory.StandardMemory = .init(&ROM, &WRAM, &ppu, BOOT);
    var cpu: Processor = .init(&mem.memory, &ppu);

    //while (cpu.PC < 256) try cpu.tick();
    //std.log.debug("T{d:0>8}  {f}  LY:{d}", .{ cpu.ClockCycle, cpu, cpu.memory.read(0xFF44) });

    // debugging setup
    // 65664 first LY=144
    // 70224 per screen refresh
    while (cpu.PC < 256 and cpu.ClockCycle < 10669688) try cpu.tick();
    for (0..20) |_| { // log the last few mcycles
        try cpu.tick();
        std.log.debug("T{d:0>8}  {f}  LY:{d}", .{ cpu.ClockCycle, cpu, cpu.memory.read(0xFF44) });
    }
}

test {
    _ = @import("gb_instruction.zig");
    _ = @import("gb_processor.zig");
    _ = @import("gb_memory.zig");
    _ = @import("gb_ppu.zig");

    _ = @import("gb_test_singlestep.zig");
}
