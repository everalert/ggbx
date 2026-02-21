const std = @import("std");

const Processor = @import("gb_processor.zig");
const BOOT = @embedFile("boot-dmg0");
var WRAM = std.mem.zeroes([0x2000]u8);
var VRAM = std.mem.zeroes([0x2000]u8);
var ROM = std.mem.zeroes([0x4000]u8);

pub fn main() !void {
    var cpu: Processor = .start;
    @memcpy(&cpu.BOOT, BOOT);
    cpu.ROM = &ROM;
    cpu.WRAM = &WRAM;
    cpu.VRAM = &VRAM;

    //while (cpu.PC < 256) try cpu.tick();
    //std.log.debug("T{d:0>8}  {f}  LY:{d}", .{ cpu.ClockCycle, cpu, cpu.memory_read(0xFF44) });

    // debugging setup
    // 65664 first LY=144
    // 70224 per screen refresh
    while (cpu.PC < 256 and cpu.ClockCycle < 10669688) try cpu.tick();
    for (0..20) |_| { // log the last few mcycles
        try cpu.tick();
        std.log.debug("T{d:0>8}  {f}  LY:{d}", .{ cpu.ClockCycle, cpu, cpu.memory_read(0xFF44) });
    }
}

test {
    _ = @import("gb_instruction.zig");
    _ = @import("gb_processor.zig");
}
