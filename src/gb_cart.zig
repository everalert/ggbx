const Cart = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

const Memory = @import("gb_memory.zig");
const BusIO = Memory.BusIO;
const BusIOVTable = Memory.BusIO.BusIOVTable;

rom: []const u8,
ram: []u8,
bus: BusIO, // unified bus; everything goes through mbc
data: [8]u8, // arbitrary data for MBC to use as state
mbc: *const MemoryBankController,

pub fn init(rom: []const u8, ram: []u8, mbc: *const MemoryBankController) Cart {
    return Cart{
        .rom = rom,
        .ram = ram,
        .mbc = mbc,
        .data = std.mem.zeroes([8]u8),
        .bus = .{ .vtbl = &BusVtbl },
    };
}

pub fn init_auto(rom: []const u8, ram: []u8) Cart {
    //assert(!rom_is_cgb(rom)); // NOTE: disabled to allow some multiplat test roms to run
    const mbc, _, _ = rom_cart_type_to_config(rom);
    return Cart{
        .rom = rom,
        .ram = ram,
        .mbc = mbc,
        .data = std.mem.zeroes([8]u8),
        .bus = .{ .vtbl = &BusVtbl },
    };
}

inline fn rom_is_cgb(rom: []const u8) bool {
    return (rom[0x143] & 0x80) > 0;
}

//                                                   MBC                          RAM   BAT
fn rom_cart_type_to_config(rom: []const u8) struct { *const MemoryBankController, bool, bool } {
    return switch (rom[0x147]) {
        0x00 => .{ &NoController, false, false },
        0x01 => .{ &MBC1, false, false },
        0x02 => .{ &MBC1, true, false },
        0x03 => .{ &MBC1, true, true },
        else => |ct| panic("unsupported cart auto-type: {X:0>2}", .{ct}),
    };
}

const BusVtbl: BusIOVTable = .{
    .read = bus_read,
    .write = bus_write,
};

fn bus_read(b: *BusIO, addr: u16) u8 {
    assert(addr < 0x8000 or (addr >= 0xA000 and addr < 0xC000));
    const self: *Cart = @alignCast(@fieldParentPtr("bus", b));
    return self.mbc.read(self, addr);
}

fn bus_write(b: *BusIO, addr: u16, value: u8) void {
    assert(addr < 0x8000 or (addr >= 0xA000 and addr < 0xC000));
    const self: *Cart = @alignCast(@fieldParentPtr("bus", b));
    self.mbc.write(self, addr, value);
}

//------------------------------------------------------------------------------

pub const MemoryBankController = struct {
    read: *const fn (c: *Cart, addr: u16) u8,
    write: *const fn (c: *Cart, addr: u16, value: u8) void,
};

//const Kind = enum { None, MBC1, MBC2, MBC3, MBC30, MBC5, MBC6, MBC7, MMM01, M161, HuC1, HuC3, TAMA5, MBC1M, EMS, WisdomTree };

pub const NoController = MemoryBankController{
    .read = no_controller_read,
    .write = no_controller_write,
};

fn no_controller_read(c: *Cart, addr: u16) u8 {
    if (addr >= 0x8000) return 0xFF;
    return c.rom[addr];
}

fn no_controller_write(_: *Cart, _: u16, _: u8) void {
    return; // write ignored entirely with no MBC
}

pub const MBC1 = MemoryBankController{
    .read = mbc1_read,
    .write = mbc1_write,
};

fn mbc1_read(c: *Cart, addr: u16) u8 {
    return switch (addr) {
        0x0000...0x3FFF => blk: {
            const bank_offset = (@as(u21, c.data[2]) << 19) * c.data[3];
            break :blk c.rom[bank_offset + addr];
        },
        0x4000...0x7FFF => blk: {
            const bank = (@as(u21, c.data[2]) << 5) | c.data[1];
            const banked_addr = (bank << 14) | (addr & 0x3FFF);
            break :blk c.rom[banked_addr];
        },
        0xA000...0xBFFF => blk: {
            // TODO: no ram or disabled ram returns undefined values; decide whether
            //  there is a better value to return here than always 0xFF
            if (c.ram.len == 0 or c.data[0] != 0b1010) return 0xFF;

            const bank_offset = (@as(u16, c.data[2]) << 13) * c.data[3];
            const banked_addr = bank_offset + (addr & 0x1FFF);
            break :blk c.ram[banked_addr];
        },
        else => unreachable,
    };
}

fn mbc1_write(c: *Cart, addr: u16, value: u8) void {
    switch (addr) {
        0x0000...0x1FFF => c.data[0] = value & 0x0F, // RAMG
        0x2000...0x3FFF => c.data[1] = @max(value & 0x1F, 1), // BANK1
        0x4000...0x5FFF => c.data[2] = value & 0x03, // BANK2
        0x6000...0x7FFF => c.data[3] = value & 0x01, // MODE
        0xA000...0xBFFF => {
            if (c.ram.len == 0 or c.data[0] != 0b1010) return;

            const bank_offset = (@as(u16, c.data[2]) << 13) * c.data[3];
            const banked_addr = bank_offset + (addr & 0x1FFF);
            c.ram[banked_addr] = value;
        },
        else => unreachable,
    }
}

//pub const MBC_MBC2 = struct {};
//pub const MBC_MBC3 = struct {};
//pub const MBC_MBC30 = struct {};
//pub const MBC_MBC5 = struct {};
//pub const MBC_MBC6 = struct {};
//pub const MBC_MBC7 = struct {};
//pub const MBC_MMM01 = struct {};
//pub const MBC_M161 = struct {};
//pub const MBC_HuC1 = struct {};
//pub const MBC_HuC3 = struct {};
//pub const MBC_TAMA5 = struct {};
//pub const MBC_MBC1M = struct {};
//pub const MBC_EMS = struct {};
//pub const MBC_WisdomTree = struct {};

//------------------------------------------------------------------------------

test {
    std.testing.refAllDecls(Cart);
}
