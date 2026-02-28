const Timer = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

const Memory = @import("gb_memory.zig");
const BusIO = Memory.BusIO;
const BusIOVTable = Memory.BusIO.BusIOVTable;

mem: *Memory,
bus: BusIO, // unified bus; everything goes through mbc

TIMA: u8,
TMA: u8,
TAC: Control,
timer: u16, // DIV
queue_tima_reset: bool,

pub fn init(mem: *Memory) Timer {
    return Timer{
        .mem = mem,
        .bus = .{ .vtbl = &BusVtbl },
        .TAC = .init,
        .TMA = 0,
        .TIMA = 0,
        .timer = 0,
        .queue_tima_reset = false,
    };
}

// t-cycle tick
pub fn tick(self: *Timer) void {
    self.timer +%= 1;
    if (self.timer % 4 == 0) return;

    if (self.queue_tima_reset) {
        self.queue_tima_reset = false;
        self.TIMA = self.TMA;
        self.mem.send_irq_timer();
    }

    if (self.TAC.Enable and self.timer % self.TAC.freq() == 0) {
        self.TIMA +%= 1;
        self.queue_tima_reset = self.TIMA == 0;
    }
}

const Control = packed struct {
    ClockSelect: u2,
    Enable: bool,
    _: u5,

    pub const init: Control = @bitCast(@as(u8, 0));

    pub inline fn freq(self: Control) u16 {
        const freq_table = [4]u16{ 0x0400, 0x0010, 0x0040, 0x0100 };
        return freq_table[self.ClockSelect];
    }
};

const BusVtbl: BusIOVTable = .{
    .read = bus_read,
    .write = bus_write,
};

fn bus_read(b: *BusIO, addr: u16) u8 {
    assert(addr >= 0xFF04);
    assert(addr <= 0xFF07);
    const self: *Timer = @alignCast(@fieldParentPtr("bus", b));
    return switch (addr) {
        0xFF04 => @truncate(self.timer >> 8),
        0xFF05 => self.TIMA,
        0xFF06 => self.TMA,
        0xFF07 => @bitCast(self.TAC),
        else => unreachable,
    };
}

fn bus_write(b: *BusIO, addr: u16, value: u8) void {
    assert(addr >= 0xFF04);
    assert(addr <= 0xFF07);
    const self: *Timer = @alignCast(@fieldParentPtr("bus", b));
    switch (addr) {
        0xFF04 => self.timer = 0, // writing resets DIV
        0xFF05 => self.TIMA = value,
        0xFF06 => self.TMA = value,
        0xFF07 => self.TAC = @bitCast(value),
        else => unreachable,
    }
}

//------------------------------------------------------------------------------

test {
    std.testing.refAllDecls(Timer);
}
