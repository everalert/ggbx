const Cart = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

const Addr = @import("gb_addr.zig");
const MMU = @import("gb_mmu.zig");
const Bus = @import("gb_bus.zig");
const BusIO = Bus.BusIO;

rom: []const u8,
ram: []u8,
bus: BusIO, // unified bus; everything goes through mbc
data: [32]u8, // arbitrary data for MBC to use as state
mbc: *const MemoryBankController,

pub fn init(rom: []const u8, ram: []u8, mbc: *const MemoryBankController) Cart {
    return Cart{
        .rom = rom,
        .ram = ram,
        .mbc = mbc,
        .data = std.mem.zeroes([32]u8),
        .bus = .{ .vtbl = &BusVtbl },
    };
}

pub fn init_auto(rom: []const u8, ram: []u8) Cart {
    //assert(!rom_is_cgb(rom)); // NOTE: disabled to allow some multiplat test roms to run
    const mbc, const use_ram, _, _, _ = rom_cart_type_to_config(rom);
    const m_size = ram_size(rom);
    //const g_size = rom_size(rom);
    //std.debug.print("init_auto   mbc={d} g_size={X:0>6} m_size={X:0>6}\n", .{ rom[0x147], g_size, m_size });
    var cart = Cart{
        .rom = rom,
        .ram = if (use_ram) ram[0..m_size] else &.{},
        .mbc = mbc,
        .data = std.mem.zeroes([32]u8),
        .bus = .{ .vtbl = &BusVtbl },
    };
    cart.mbc.init(&cart);
    return cart;
}

// t-cycles
pub fn tick(self: *Cart) void {
    self.mbc.tick(self);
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

// FIXME: special case for MBC2 (0x200 nibbles)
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
///                                                  MBC                          RAM   BAT   RMBL  RTC
fn rom_cart_type_to_config(rom: []const u8) struct { *const MemoryBankController, bool, bool, bool, bool } {
    return switch (rom[0x147]) {
        0x00 => .{ &NoMBC, false, false, false, false },
        // MBC1
        0x01 => .{ &MBC1, false, false, false, false },
        0x02 => .{ &MBC1, true, false, false, false },
        0x03 => .{ &MBC1, true, true, false, false },
        // MBC2
        0x05 => .{ &MBC2, true, false, false, false }, // WARN: officially "no" ram, but onboard 0x200 nibbles
        0x06 => .{ &MBC2, true, true, false, false }, // WARN: officially "no" ram, but onboard 0x200 nibbles
        // MMM01
        //0x0B => .{ &MMM01, false, false, false, false },
        //0x0C => .{ &MMM01, true, false, false, false },
        //0x0D => .{ &MMM01, true, true, false, false },
        // MBC3
        0x0F => .{ &MBC3, false, false, false, true },
        0x10 => .{ &MBC3, true, true, false, true },
        0x11 => .{ &MBC3, false, false, false, false },
        0x12 => .{ &MBC3, true, false, false, false },
        0x13 => .{ &MBC3, true, true, false, false },
        // MBC5
        0x19 => .{ &MBC5, false, false, false, false },
        0x1A => .{ &MBC5, true, false, false, false },
        0x1B => .{ &MBC5, true, true, false, false },
        0x1C => .{ &MBC5, false, false, true, false },
        0x1D => .{ &MBC5, true, false, true, false },
        0x1E => .{ &MBC5, true, true, true, false },
        else => |ct| panic("unsupported cart auto-type: {X:0>2}", .{ct}),
    };
}

const BusVtbl: BusIO.VTable = .{
    .read = bus_read,
    .write = bus_write,
};

fn bus_read(b: *BusIO, addr: u16) u8 {
    assert(addr < Addr.VRAM or (addr >= Addr.CRAM and addr <= Addr.CRAM_END));
    const self: *Cart = @alignCast(@fieldParentPtr("bus", b));
    return self.mbc.read(self, addr);
}

fn bus_write(b: *BusIO, addr: u16, value: u8) void {
    assert(addr < Addr.VRAM or (addr >= Addr.CRAM and addr <= Addr.CRAM_END));
    const self: *Cart = @alignCast(@fieldParentPtr("bus", b));
    self.mbc.write(self, addr, value);
}

//------------------------------------------------------------------------------

// FIXME: review init functions; e.g. may need to set a non-zero minimum value
//  in some registers

pub const MemoryBankController = struct {
    init: *const fn (c: *Cart) void,
    tick: *const fn (c: *Cart) void, // t-cycles
    read: *const fn (c: *Cart, addr: u16) u8,
    write: *const fn (c: *Cart, addr: u16, value: u8) void,
};

//const Kind = enum { None, MBC1, MBC2, MBC3, MBC30, MBC5, MBC6, MBC7, MMM01, M161, HuC1, HuC3, TAMA5, MBC1M, EMS, WisdomTree };

pub const NoMBC = MemoryBankController{
    .init = no_mbc_init,
    .tick = no_mbc_tick,
    .read = no_mbc_read,
    .write = no_mbc_write,
};

fn no_mbc_init(_: *Cart) void {
    return;
}

fn mbc_init_standard_reg1(c: *Cart) void {
    c.data[1] = 1; // MBC1_BANK1, etc.
}

fn no_mbc_tick(_: *Cart) void {
    return; // do nothing; tick is primarily for realtime add-ons (RTC, rumble, etc.)
}

fn no_mbc_read(c: *Cart, addr: u16) u8 {
    if (addr >= Addr.VRAM) return 0xFF;
    return c.rom[addr];
}

fn no_mbc_write(_: *Cart, _: u16, _: u8) void {
    return; // write ignored entirely with no MBC
}

pub const MBC1 = MemoryBankController{
    .init = mbc_init_standard_reg1,
    .tick = no_mbc_tick,
    .read = mbc1_read,
    .write = mbc1_write,
};

const MBC1_RAMG = 0;
const MBC1_BANK1 = 1;
const MBC1_BANK2 = 2;
const MBC1_MODE = 3;

fn mbc1_read(c: *Cart, addr: u16) u8 {
    return switch (addr) {
        Addr.ROM0...Addr.ROM0_END,
        => c.rom[(@as(u21, 0x80000) * c.data[MBC1_BANK2] * c.data[MBC1_MODE] + addr) % c.rom.len],
        Addr.ROM1...Addr.ROM1_END,
        => return c.rom[(@as(u21, 0x80000) * c.data[MBC1_BANK2] + @as(u21, 0x4000) * c.data[MBC1_BANK1] + (addr & 0x3FFF)) % c.rom.len],
        Addr.CRAM...Addr.CRAM_END,
        => blk: {
            // TODO: no ram or disabled ram returns undefined values; decide whether
            //  there is a better value to return here than always 0xFF
            if (c.ram.len == 0 or c.data[MBC1_RAMG] != 0b1010) return 0xFF;

            const bank_offset = @as(u16, 0x2000) * c.data[MBC1_BANK2] * c.data[MBC1_MODE];
            const banked_addr = bank_offset + (addr & 0x1FFF);
            break :blk c.ram[banked_addr % c.ram.len];
        },
        else => unreachable,
    };
}

fn mbc1_write(c: *Cart, addr: u16, value: u8) void {
    switch (addr) {
        Addr.ROM0A...Addr.ROM0A_END => c.data[MBC1_RAMG] = value & 0x0F,
        Addr.ROM0B...Addr.ROM0B_END => c.data[MBC1_BANK1] = @max(value & 0x1F, 1),
        Addr.ROM1A...Addr.ROM1A_END => c.data[MBC1_BANK2] = value & 0x03,
        Addr.ROM1B...Addr.ROM1B_END => c.data[MBC1_MODE] = value & 0x01,
        Addr.CRAM...Addr.CRAM_END => {
            if (c.ram.len == 0 or c.data[MBC1_RAMG] != 0b1010) return;

            const bank_offset = @as(u16, 0x2000) * c.data[MBC1_BANK2] * c.data[MBC1_MODE];
            const banked_addr = bank_offset + (addr & 0x1FFF);
            c.ram[banked_addr % c.ram.len] = value;
        },
        else => unreachable,
    }
}

pub const MBC2 = MemoryBankController{
    .init = mbc_init_standard_reg1,
    .tick = no_mbc_tick,
    .read = mbc2_read,
    .write = mbc2_write,
};

// WARN: apparently default ROMB is 1, not 0; impl?

const MBC2_RAMG = 0;
const MBC2_ROMB = 1;

fn mbc2_read(c: *Cart, addr: u16) u8 {
    return switch (addr) {
        Addr.ROM0...Addr.ROM0_END => c.rom[addr],
        Addr.ROM1...Addr.ROM1_END,
        => c.rom[(@as(usize, 0x4000) * c.data[MBC2_ROMB] + (addr & 0x3FFF)) % c.rom.len],
        Addr.CRAM...Addr.CRAM_END => {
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
        Addr.ROM0...Addr.ROM0_END => switch (@as(u1, @truncate((addr & 0x100) >> 8))) {
            0 => c.data[MBC2_RAMG] = value & 0x0F,
            1 => c.data[MBC2_ROMB] = @max(value & 0x0F, 1),
        },
        Addr.ROM1...Addr.ROM1_END => {}, // FIXME: confirm do nothing here
        Addr.CRAM...Addr.CRAM_END => {
            if (c.ram.len == 0 or c.data[MBC2_RAMG] != 0b1010) return;
            c.ram[addr & 0x1FF] = value & 0x0F; // 4-bit ram
        },
        else => unreachable,
    }
}

pub const MBC3 = MemoryBankController{
    .init = mbc_init_standard_reg1,
    .tick = mbc3_tick,
    .read = mbc3_read,
    .write = mbc3_write,
};

// TODO: check if endianness matters here wrt packed structs (i.e. for day counter)
// NOTE: aligned to match MBC3 registers
pub const RTC = packed struct(u72) {
    Clock: u32,
    S: u8, // u6 + padding
    M: u8, // u6 + padding
    H: u8, // u5 + padding
    D: u9,
    _: u5,
    Halt: bool,
    Carry: bool,
};

const MBC3_RAMG = 0;
const MBC3_ROMB = 1;
const MBC3_RAMB = 2;
const MBC3_RLAT = 3; // latch
const MBC3_RTC = 4; // u32 clock timer
const MBC3_RTCS = 0x08; // NOTE: values are picked so that game values can be used to index these directly
const MBC3_RTCM = 0x09;
const MBC3_RTCH = 0x0A;
const MBC3_RTCDL = 0x0B;
const MBC3_RTCDH = 0x0C;
const MBC3_LAT_RTCS = 0x18;
const MBC3_LAT_RTCM = 0x19;
const MBC3_LAT_RTCH = 0x1A;
const MBC3_LAT_RTCDL = 0x1B;
const MBC3_LAT_RTCDH = 0x1C;

fn mbc3_tick(c: *Cart) void {
    const rtc: *align(1) RTC = std.mem.bytesAsValue(RTC, c.data[MBC3_RTC .. MBC3_RTC + 11]);
    if (rtc.Halt) return;

    rtc.Clock = (rtc.Clock + 1) % 4194304; // FIXME: confirm this actually holds for off-clockrate game boys
    if (rtc.Clock > 0) return;

    rtc.S = (rtc.S + 1) % 60;
    if (rtc.S > 0) return;

    rtc.M = (rtc.M + 1) % 60;
    if (rtc.M > 0) return;

    rtc.H = (rtc.H + 1) % 24;
    if (rtc.H > 0) return;

    rtc.D +%= 1;
    if (rtc.D == 0) rtc.Carry = true;
}

fn mbc3_read(c: *Cart, addr: u16) u8 {
    return switch (addr) {
        Addr.ROM0...Addr.ROM0_END => c.rom[addr],
        Addr.ROM1...Addr.ROM1_END,
        => c.rom[(@as(usize, 0x4000) * c.data[MBC3_ROMB] + (addr & 0x3FFF)) % c.rom.len],
        Addr.CRAM...Addr.CRAM_END => blk: switch (c.data[MBC3_RAMB]) {
            0x00...0x03 => {
                // TODO: no ram or disabled ram returns undefined values; decide
                //  whether there is a better value to return here than always 0xFF
                if (c.ram.len == 0 or c.data[MBC3_RAMG] != 0b1010) break :blk 0xFF;
                break :blk c.ram[(@as(usize, 0x2000) * c.data[MBC3_RAMB] + (addr & 0x1FFF)) % c.ram.len];
            },
            0x08...0x0C => break :blk c.data[0x10 + c.data[MBC3_RAMB]],
            else => 0xFF, // FIXME: confirm what happens when invalid value set
        },
        else => unreachable,
    };
}

fn mbc3_write(c: *Cart, addr: u16, value: u8) void {
    switch (addr) {
        Addr.ROM0A...Addr.ROM0A_END => c.data[MBC3_RAMG] = value & 0x0F,
        Addr.ROM0B...Addr.ROM0B_END => c.data[MBC3_ROMB] = @max(value & 0x7F, 1),
        Addr.ROM1A...Addr.ROM1A_END => c.data[MBC3_RAMB] = value & 0x0F,
        Addr.ROM1B...Addr.ROM1B_END => {
            if (c.data[MBC3_RLAT] == 0 and value == 1) {
                c.data[MBC3_LAT_RTCS] = c.data[MBC3_RTCS];
                c.data[MBC3_LAT_RTCM] = c.data[MBC3_RTCM];
                c.data[MBC3_LAT_RTCH] = c.data[MBC3_RTCH];
                c.data[MBC3_LAT_RTCDL] = c.data[MBC3_RTCDL];
                c.data[MBC3_LAT_RTCDH] = c.data[MBC3_RTCDH];
            }
            c.data[MBC3_RLAT] = value;
        },
        Addr.CRAM...Addr.CRAM_END => {
            switch (c.data[MBC3_RAMB]) {
                0x00...0x03 => {
                    if (c.ram.len == 0 or c.data[MBC3_RAMG] != 0b1010) return;
                    c.ram[@as(usize, 0x2000) * c.data[MBC3_RAMB] + (addr & 0x1FFF)] = value;
                },
                0x08...0x0C => c.data[c.data[MBC3_RAMB]] = value,
                else => {}, // FIXME: confirm what happens when invalid value set
            }
        },
        else => unreachable,
    }
}

pub const MBC5 = MemoryBankController{
    .init = no_mbc_init,
    .tick = no_mbc_tick,
    .read = mbc5_read,
    .write = mbc5_write,
};

const MBC5_RAMG = 0;
const MBC5_ROMB0 = 1;
const MBC5_ROMB1 = 2;
const MBC5_RAMB = 3;

fn mbc5_read(c: *Cart, addr: u16) u8 {
    return switch (addr) {
        Addr.ROM0...Addr.ROM0_END => c.rom[addr],
        Addr.ROM1...Addr.ROM1_END,
        => c.rom[(@as(u23, 0x400000) * c.data[MBC5_ROMB1] + @as(u23, 0x4000) * c.data[MBC5_ROMB0] + (addr & 0x3FFF)) % c.rom.len],
        Addr.CRAM...Addr.CRAM_END => blk: {
            // TODO: no ram or disabled ram returns undefined values; decide whether
            //  there is a better value to return here than always 0xFF
            if (c.ram.len == 0 or c.data[MBC5_RAMG] != 0b1010) break :blk 0xFF;
            const bank_addr = @as(u16, 0x2000) * c.data[MBC5_RAMB] + (addr & 0x1FFF);
            break :blk c.ram[bank_addr % c.ram.len];
        },
        else => unreachable,
    };
}

fn mbc5_write(c: *Cart, addr: u16, value: u8) void {
    switch (addr) {
        Addr.ROM0AA...Addr.ROM0AA_END => c.data[MBC5_RAMG] = value,
        Addr.ROM0BA...Addr.ROM0BA_END => c.data[MBC5_ROMB0] = value,
        Addr.ROM0BB...Addr.ROM0BB_END => c.data[MBC5_ROMB1] = value & 0x01,
        Addr.ROM1A...Addr.ROM1A_END => c.data[MBC5_RAMB] = value & 0x0F,
        Addr.ROM1B...Addr.ROM1B_END => {}, // unmapped for write
        Addr.CRAM...Addr.CRAM_END => {
            if (c.ram.len == 0 or c.data[MBC5_RAMG] != 0b1010) return;
            const bank_addr = (@as(u16, c.data[MBC5_RAMB]) << 13) + (addr & 0x1FFF);
            c.ram[bank_addr % c.ram.len] = value;
        },
        else => unreachable,
    }
}

//pub const MBC_MBC30 = struct {};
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
