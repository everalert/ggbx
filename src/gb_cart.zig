const Cart = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

const Memory = @import("gb_memory.zig");
const BusIO = Memory.BusIO;
const BusIOVTable = Memory.BusIO.BusIOVTable;

rom: []const u8,
ram: []u8,
bus: BusIO,
mbc: *const MemoryBankController,

pub fn init(rom: []const u8, ram: []u8, mbc: *const MemoryBankController) Cart {
    return Cart{
        .rom = rom,
        .ram = ram,
        .mbc = mbc,
        .bus = .{ .vtbl = &BusVtbl },
    };
}

pub fn read(self: *Cart, addr: u16) u8 {
    assert(addr < 0x8000);
    return self.bus.vtbl.read(&self.bus, addr);
}

pub fn write(self: *Cart, addr: u16, value: u8) void {
    self.bus.vtbl.write(&self.bus, addr, value);
}

const BusVtbl: BusIOVTable = .{
    .read = bus_read,
    .write = bus_write,
};

// TODO: MBC
fn bus_read(b: *BusIO, addr: u16) u8 {
    assert(addr < 0x8000);
    const self: *Cart = @alignCast(@fieldParentPtr("bus", b));
    return self.rom[addr];
}

// TODO: MBC
fn bus_write(b: *BusIO, addr: u16, value: u8) void {
    assert(addr < 0x8000);
    const self: *Cart = @alignCast(@fieldParentPtr("bus", b));
    _ = value;
    _ = self;
    return;
}

//------------------------------------------------------------------------------

const MemoryBankController = struct {
    // zig fmt: off
    const Kind = enum { 
        None, MBC1, MBC2, MBC3, MBC30, MBC5, MBC6, MBC7, MMM01, M161, 
        HuC1, HuC3, TAMA5, MBC1M, EMS, WisdomTree 
    };
    // zig fmt: on
};
