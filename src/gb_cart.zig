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
    const mbc, const use_ram, _, _ = rom_cart_type_to_config(rom);
    return Cart{
        .rom = rom,
        .ram = if (use_ram) ram[0..ram_size(rom)] else &.{},
        .mbc = mbc,
        .data = std.mem.zeroes([8]u8),
        .bus = .{ .vtbl = &BusVtbl },
    };
}

fn rom_is_cgb(rom: []const u8) bool {
    return (rom[0x143] & 0x80) > 0;
}

// TODO: 0x51, 0x52, 0x53?
fn rom_size(rom: []const u8) u24 {
    const size = rom[0x148];
    if (size > 8) panic("unsupported ROM size: 0x{X:0>2}", .{size});
    return @as(u24, 0x8000) << @as(u4, @truncate(size));
}

// FIXME: special case for MBC2 (512 nibbles)
fn ram_size(rom: []const u8) u24 {
    const size = rom[0x149];
    return switch (size) {
        0x00 => 0x0,
        0x01 => 0x800, // 2KiB
        0x02 => 0x2000, // 8KiB
        0x03 => 0x8000, // 32KiB
        0x04 => 0x20000, // 128KiB
        0x05 => 0x10000, // 64KiB
        else => panic("unsupported RAM size: 0x{X:0>2}", .{size}),
    };
}

// NOTE: "battery" means the ram is also a savefile
//                                                   MBC                          RAM   BAT   RMBL
fn rom_cart_type_to_config(rom: []const u8) struct { *const MemoryBankController, bool, bool, bool } {
    return switch (rom[0x147]) {
        0x00 => .{ &NoController, false, false, false },
        0x01 => .{ &MBC1, false, false, false },
        0x02 => .{ &MBC1, true, false, false },
        0x03 => .{ &MBC1, true, true, false },
        0x05 => .{ &MBC2, true, false, false }, // WARN: officially "no" ram, but has onboard 0x200 nibbles
        0x06 => .{ &MBC2, true, true, false }, // WARN: officially "no" ram, but has onboard 0x200 nibbles
        0x19 => .{ &MBC5, false, false, false },
        0x1A => .{ &MBC5, true, false, false },
        0x1B => .{ &MBC5, true, true, false },
        0x1C => .{ &MBC5, false, false, true },
        0x1D => .{ &MBC5, true, false, true },
        0x1E => .{ &MBC5, true, true, true },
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

const MBC1_RAMG = 0;
const MBC1_BANK1 = 1;
const MBC1_BANK2 = 2;
const MBC1_MODE = 3;

fn mbc1_read(c: *Cart, addr: u16) u8 {
    return switch (addr) {
        0x0000...0x3FFF => blk: {
            const bank_offset = (@as(u21, c.data[MBC1_BANK2]) << 19) * c.data[MBC1_MODE];
            break :blk c.rom[bank_offset + addr];
        },
        0x4000...0x7FFF => blk: {
            const bank = (@as(u21, c.data[MBC1_BANK2]) << 5) | c.data[MBC1_BANK1];
            const banked_addr = (bank << 14) | (addr & 0x3FFF);
            break :blk c.rom[banked_addr];
        },
        0xA000...0xBFFF => blk: {
            // TODO: no ram or disabled ram returns undefined values; decide whether
            //  there is a better value to return here than always 0xFF
            if (c.ram.len == 0 or c.data[MBC1_RAMG] != 0b1010) return 0xFF;

            const bank_offset = (@as(u16, c.data[MBC1_BANK2]) << 13) * c.data[MBC1_MODE];
            const banked_addr = bank_offset + (addr & 0x1FFF);
            break :blk c.ram[banked_addr];
        },
        else => unreachable,
    };
}

fn mbc1_write(c: *Cart, addr: u16, value: u8) void {
    switch (addr) {
        0x0000...0x1FFF => c.data[MBC1_RAMG] = value & 0x0F,
        0x2000...0x3FFF => c.data[MBC1_BANK1] = @max(value & 0x1F, 1),
        0x4000...0x5FFF => c.data[MBC1_BANK2] = value & 0x03,
        0x6000...0x7FFF => c.data[MBC1_MODE] = value & 0x01,
        0xA000...0xBFFF => {
            if (c.ram.len == 0 or c.data[MBC1_RAMG] != 0b1010) return;

            const bank_offset = (@as(u16, c.data[MBC1_BANK2]) << 13) * c.data[MBC1_MODE];
            const banked_addr = bank_offset + (addr & 0x1FFF);
            c.ram[banked_addr] = value;
        },
        else => unreachable,
    }
}

pub const MBC2 = MemoryBankController{
    .read = mbc2_read,
    .write = mbc2_write,
};

// WARN: apparently default ROMB is 1, not 0; impl?

const MBC2_RAMG = 0;
const MBC2_ROMB = 1;

fn mbc2_read(c: *Cart, addr: u16) u8 {
    return switch (addr) {
        0x0000...0x3FFF => c.rom[addr],
        0x4000...0x7FFF => c.rom[@as(usize, 0x4000) * c.data[MBC2_ROMB] + (addr & 0x3FFF)],
        0xA000...0xBFFF => {
            // TODO: disabled ram returns undefined values, and accessed ram is
            //  undefined in the upper bits; decide whether there is a better
            //  value to return here than always 0xFx/0xFF
            if (c.ram.len == 0 or c.data[MBC2_RAMG] != 0b1010) return 0xFF;
            return 0xF0 | c.ram[addr & 0x1FF]; // 4-bit ram
        },
        else => unreachable,
    };
}

fn mbc2_write(c: *Cart, addr: u16, value: u8) void {
    switch (addr) {
        0x0000...0x3FFF => switch (@as(u1, @truncate((addr & 0x100) >> 8))) {
            0 => c.data[MBC2_RAMG] = value & 0x0F,
            1 => c.data[MBC2_ROMB] = @max(value & 0x0F, 1),
        },
        0x4000...0x7FFF => {}, // FIXME: confirm do nothing here
        0xA000...0xBFFF => {
            if (c.ram.len == 0 or c.data[MBC2_RAMG] != 0b1010) return;
            c.ram[addr & 0x1FF] = value & 0x0F; // 4-bit ram
        },
        else => unreachable,
    }
}

pub const MBC5 = MemoryBankController{
    .read = mbc5_read,
    .write = mbc5_write,
};

// FIXME: impl ram wrapping? (also for MBC1)

const MBC5_RAMG = 0;
const MBC5_ROMB0 = 1;
const MBC5_ROMB1 = 2;
const MBC5_RAMB = 3;

fn mbc5_read(c: *Cart, addr: u16) u8 {
    return switch (addr) {
        0x0000...0x3FFF => c.rom[addr],
        0x4000...0x7FFF => blk: {
            const bank = (@as(u22, c.data[MBC5_ROMB1]) << 8) | c.data[MBC5_ROMB0];
            const bank_addr = (bank << 14) | (addr & 0x3FFF);
            break :blk c.rom[bank_addr];
        },
        0xA000...0xBFFF => blk: {
            // TODO: no ram or disabled ram returns undefined values; decide whether
            //  there is a better value to return here than always 0xFF
            if (c.ram.len == 0 or c.data[MBC5_RAMG] != 0b1010) break :blk 0xFF;
            const bank_addr = (@as(u16, c.data[MBC5_RAMB]) << 13) + (addr & 0x1FFF);
            break :blk c.ram[bank_addr];

            //const bank_offset = (@as(u16, c.data[2]) << 13) * c.data[3];
            //const banked_addr = bank_offset + (addr & 0x1FFF);
            //break :blk c.ram[banked_addr];
        },
        else => unreachable,
    };
}

fn mbc5_write(c: *Cart, addr: u16, value: u8) void {
    switch (addr) {
        0x0000...0x1FFF => c.data[MBC5_RAMG] = value,
        0x2000...0x2FFF => c.data[MBC5_ROMB0] = value,
        0x3000...0x3FFF => c.data[MBC5_ROMB1] = value & 0x01,
        0x4000...0x5FFF => c.data[MBC5_RAMB] = value & 0x0F,
        0x6000...0x7FFF => {}, // unmapped for write
        0xA000...0xBFFF => {
            if (c.ram.len == 0 or c.data[MBC5_RAMG] != 0b1010) return;
            const bank_addr = (@as(u16, c.data[MBC5_RAMB]) << 13) + (addr & 0x1FFF);
            c.ram[bank_addr] = value;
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
