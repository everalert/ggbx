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

    while (cpu.PC < 256) try cpu.tick();
}

test {
    _ = @import("gb_instruction.zig");
    _ = @import("gb_processor.zig");
}
