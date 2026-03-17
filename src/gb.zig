const std = @import("std");

test {
    std.testing.refAllDecls(@This());

    _ = @import("gb_addr.zig");
    _ = @import("gb_bus.zig");
    _ = @import("gb_cpu.zig");
    _ = @import("gb_mmu.zig");
    _ = @import("gb_ppu.zig");
    _ = @import("gb_apu.zig");
    _ = @import("gb_cart.zig");
    _ = @import("gb_timer.zig");
    _ = @import("gb_instruction.zig");
}
