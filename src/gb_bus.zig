const Bus = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

const MMU = @import("gb_mmu.zig");
const CPU = @import("gb_cpu.zig");
const PPU = @import("gb_ppu.zig");
const APU = @import("gb_apu.zig");
const Cart = @import("gb_cart.zig");
const Timer = @import("gb_timer.zig");
const Joypad = @import("gb_joypad.zig");

mmu: MMU,
bus: BusIO,
clock: u64,

cpu: *CPU,
ppu: *PPU,
apu: *APU,
timer: *Timer,
joypad: *Joypad,
cart: *Cart,
WRAM: []u8,
BOOT: []const u8,

OAM: [0xA0]u8,
IOREG: [0x100]u8, // IO, HRAM, IER
DMA: u8,
DMA_timer: u16,
DMA_queued: bool,

pub const BusIO = struct {
    vtbl: *const VTable,

    pub const VTable = struct {
        read: *const fn (b: *BusIO, addr: u16) u8,
        write: *const fn (b: *BusIO, addr: u16, value: u8) void,
    };
};

pub fn init(
    cpu: *CPU,
    ppu: *PPU,
    apu: *APU,
    timer: *Timer,
    joypad: *Joypad,
    cart: *Cart,
    wram: []u8,
    boot: []const u8,
) Bus {
    assert(wram.len == 0x2000);
    assert(boot.len == 0x100);
    return Bus{
        .mmu = .{ .vtbl = &MMUVtbl },
        .bus = .{ .vtbl = &BusVtbl },
        .clock = 0,
        .cpu = cpu,
        .ppu = ppu,
        .apu = apu,
        .timer = timer,
        .joypad = joypad,
        .cart = cart,
        .WRAM = wram,
        .BOOT = boot,
        .IOREG = std.mem.zeroes([0x100]u8),
        .OAM = std.mem.zeroes([0xA0]u8),
        .DMA = 0,
        .DMA_timer = 0,
        .DMA_queued = false,
    };
}

// t-cycle tick
pub fn tick(self: *Bus) void {
    self.clock += 1;

    self.DMA_timer -|= 1;
    if (self.clock % 4 == 0 and self.DMA_queued) { // DMA is delayed by 1 m-cycle
        self.DMA_queued = false;
        self.DMA_timer = 160 * 4; // t-cycles remaining where DMA blocks normal memory access
        const source = @as(u16, self.DMA) << 8;
        for (0..160) |i| self.OAM[i] = self.mmu.read(source + @as(u16, @truncate(i)));
    }

    self.timer.tick();
    self.cpu.tick() catch |e| panic("bus.tick    cpu.tick error: {t}", .{e});
    self.ppu.tick();
    self.apu.tick();
    self.cart.tick();
}

//------------------------------------------------------------------------------

const MMUVtbl: MMU.VTable = .{
    .read = mmu_read,
    .write = mmu_write,
};

fn mmu_read(m: *MMU, addr: u16) u8 {
    const self: *Bus = @alignCast(@fieldParentPtr("mmu", m));
    const bus = self.mmu_map(addr);
    return bus.vtbl.read(bus, addr);
}

fn mmu_write(m: *MMU, addr: u16, value: u8) void {
    const self: *Bus = @alignCast(@fieldParentPtr("mmu", m));
    const bus = self.mmu_map(addr);
    bus.vtbl.write(bus, addr, value);
}

// NOTE: component-owned bus handlers are responsible for converting the
//  address to the local range
fn mmu_map(self: *Bus, addr: u16) *BusIO {
    return switch (addr) {
        0x0000...0x00FF => if (self.IOREG[0x50] & 0x01 > 0) &self.cart.bus else &self.bus, // ROM/BOOT
        0x0100...0x7FFF => &self.cart.bus, // ROM
        0xA000...0xBFFF => &self.cart.bus, // SRAM
        0x8000...0x9FFF => &self.ppu.bus, // VRAM
        0xFE00...0xFE9F => &self.bus, // OAM
        0xFF00 => &self.joypad.bus, // JOYP/P1
        0xFF04...0xFF07 => &self.timer.bus, // DIV/Timer
        0xFF10...0xFF26 => &self.apu.bus, // APU Registers
        0xFF30...0xFF3F => &self.apu.bus, // APU Wave RAM
        0xFF40...0xFF45 => &self.ppu.bus, // PPU/LCD Registers
        0xFF46 => &self.bus, // OAM DMA managed directly on memory bus
        0xFF47...0xFF4B => &self.ppu.bus, // PPU/LCD Registers
        else => &self.bus,
    };
}

//------------------------------------------------------------------------------

const BusVtbl: BusIO.VTable = .{
    .read = internal_read,
    .write = internal_write,
};

fn internal_read(b: *BusIO, addr: u16) u8 {
    const self: *Bus = @alignCast(@fieldParentPtr("bus", b));

    return switch (addr) {
        0x0000...0x00FF => self.BOOT[addr],
        0xFF46 => self.DMA,
        else => if (self.internal_map(addr)) |p| p.* else 0xFF,
    };
}

fn internal_write(b: *BusIO, addr: u16, value: u8) void {
    const self: *Bus = @alignCast(@fieldParentPtr("bus", b));

    switch (addr) {
        0x0000...0x00FF => return,
        0xFF01 => {
            // print out serial byte writes for blargg roms
            //std.debug.print("{c}", .{value});
            self.IOREG[0x01] = value;
        },
        // FIXME: control memory access during DMA activity (writes ignored,
        // reads come from currently transferring byte)
        0xFF46 => if (self.DMA_timer == 0) {
            //std.debug.print("DMA SET TO {X:0>2}\n", .{value});
            self.DMA = value;
            self.DMA_queued = true;
        },
        else => {
            if (self.internal_map(addr)) |p| p.* = value;
        },
    }
}

// TODO: really need to ditch this and use read/write callbacks for different
//  sections, because the behaviour of attempting to read/write depends on
//  internal state. for example, the ROM should return all 1-bits when there
//  is no cartridge inserted, which affects how the boot sequence looks
fn internal_map(self: *Bus, addr: u16) ?*u8 {
    return switch (addr) {
        // Work RAM
        0xC000...0xDFFF => &self.WRAM[addr & 0x1FFF],
        // Echo RAM
        0xE000...0xFDFF => &self.WRAM[addr & 0x1FFF],
        // OAM
        0xFE00...0xFE9F => &self.OAM[addr - 0xFE00],
        // "not usable" memory
        0xFEA0...0xFEFF => null, // FIXME: check if there is any special behaviour needed here
        // IO, HRAM, IER
        0xFF01...0xFF02 => &self.IOREG[addr & 0xFF], // SB, SE
        0xFF03 => null,
        0xFF08...0xFF0E => null,
        0xFF0F => &self.IOREG[addr & 0xFF], // IF
        0xFF27...0xFF2F => null,
        0xFF4C...0xFFFE => &self.IOREG[addr & 0xFF],
        0xFFFF => &self.cpu.IE, // FIXME: confirm mapping direct to cpu reg is actually correct
        // implemented elsewhere
        0x0000...0x00FF, // ROM/BOOT
        0x0100...0x7FFF, // ROM
        0xA000...0xBFFF, // SRAM
        0x8000...0x9FFF, // VRAM
        0xFF00, // JOYP/P1
        0xFF04...0xFF07, // Timer
        0xFF10...0xFF26, // APU Registers
        0xFF30...0xFF3F, // APU Wave RAM
        0xFF40...0xFF45, // PPU/LCD Registers
        0xFF46, // OAM DMA
        0xFF47...0xFF4B, // PPU/LCD Registers
        => panic("memory region fallback mapping illegal ({X:0>4})", .{addr}),
    };
}

//------------------------------------------------------------------------------

test {
    std.testing.refAllDecls(Bus);
}
