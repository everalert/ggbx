//! memory mapping interface
//!
//! primary purpose of making this an interface is to facilitate testability
const MMU = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

const CPU = @import("gb_cpu.zig");
const PPU = @import("gb_ppu.zig");
const APU = @import("gb_apu.zig");
const Timer = @import("gb_timer.zig");
const Cart = @import("gb_cart.zig");
const Joypad = @import("gb_joypad.zig");

vtbl: *const VTable,

pub const VTable = struct {
    read: *const fn (m: *MMU, addr: u16) u8,
    write: *const fn (m: *MMU, addr: u16, value: u8) void,

    pub const NullVtbl = VTable{ .read = null_read, .write = null_write };

    fn null_read(_: *MMU, _: u16) u8 {
        return 0xFF;
    }

    fn null_write(_: *MMU, _: u16, _: u8) void {}
};

// t-cycle tick
pub inline fn tick(self: *MMU) void {
    self.vtbl.tick(self);
}

pub inline fn read(self: *MMU, addr: u16) u8 {
    return self.vtbl.read(self, addr);
}

pub inline fn write(self: *MMU, addr: u16, value: u8) void {
    self.vtbl.write(self, addr, value);
}

pub fn send_irq_vblank(self: *MMU) void {
    self.send_irq(0);
}

pub fn send_irq_stat(self: *MMU) void {
    self.send_irq(1);
}

pub fn send_irq_timer(self: *MMU) void {
    self.send_irq(2);
}

pub fn send_irq_serial(self: *MMU) void {
    self.send_irq(3);
}

pub fn send_irq_joypad(self: *MMU) void {
    self.send_irq(4);
}

inline fn send_irq(self: *MMU, index: u3) void {
    assert(index < 5);
    const int_flag = self.read(0xFF0F);
    self.write(0xFF0F, int_flag | (@as(u8, 1) << index));
}

//------------------------------------------------------------------------------

test {
    std.testing.refAllDecls(MMU);
}
