const std = @import("std");

const Processor = @import("gb_processor.zig");
const bootrom = @embedFile("boot-dmg0");
var memory = std.mem.zeroes([0x10000]u8);

pub fn main() !void {
    var cpu: Processor = .start;
    cpu.Memory = &memory;
    @memcpy(cpu.Memory[0..bootrom.len], bootrom);
    while (cpu.PC < 256) try cpu.tick(bootrom);
}

test {
    _ = @import("gb_instruction.zig");
    _ = @import("gb_processor.zig");
}
