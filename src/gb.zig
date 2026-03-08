const std = @import("std");

test {
    std.testing.refAllDecls(@This());

    _ = @import("gb_instruction.zig");
    _ = @import("gb_processor.zig");
    _ = @import("gb_memory.zig");
    _ = @import("gb_ppu.zig");
    _ = @import("gb_apu.zig");
    _ = @import("gb_cart.zig");
    _ = @import("gb_timer.zig");
}
