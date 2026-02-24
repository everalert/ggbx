//! memory mapping interface
//!
//! primary purpose of making this an interface is to facilitate testability
const Memory = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

const PPU = @import("gb_ppu.zig");
const Processor = @import("gb_processor.zig");

vtbl: *const VTable,

pub inline fn read(self: *Memory, addr: u16) u8 {
    return self.vtbl.read(self, addr);
}

pub inline fn write(self: *Memory, addr: u16, value: u8) void {
    self.vtbl.write(self, addr, value);
}

pub fn send_irq_vblank(self: *Memory) void {
    self.send_irq(0);
}

pub fn send_irq_stat(self: *Memory) void {
    self.send_irq(1);
}

pub fn send_irq_timer(self: *Memory) void {
    self.send_irq(2);
}

pub fn send_irq_serial(self: *Memory) void {
    self.send_irq(3);
}

pub fn send_irq_joypad(self: *Memory) void {
    self.send_irq(4);
}

inline fn send_irq(self: *Memory, index: u3) void {
    assert(index < 5);
    const int_flag = self.read(0xFF0F);
    self.write(0xFF0F, int_flag | (@as(u8, 1) << index));
}

pub const VTable = struct {
    read: *const fn (m: *Memory, addr: u16) u8,
    write: *const fn (m: *Memory, addr: u16, value: u8) void,

    pub const NullVtbl = VTable{
        .read = null_read,
        .write = null_write,
    };

    fn null_read(_: *Memory, _: u16) u8 {
        return 0xFF;
    }

    fn null_write(_: *Memory, _: u16, _: u8) void {}
};

pub const NullMemory = Memory{ .vtbl = &VTable.NullVtbl };

//------------------------------------------------------------------------------

pub const StandardMemory = struct {
    memory: Memory,

    CPU: *Processor,
    PPU: *PPU,
    ROM: []u8,
    WRAM: []u8,
    BOOT: [0x100]u8,
    IOREG: [0x100]u8, // IO, HRAM, IER

    const vtbl: VTable = .{
        .read = StandardMemory.read,
        .write = StandardMemory.write,
    };

    pub fn init(cpu: *Processor, ppu: *PPU, rom: []u8, wram: []u8, bootrom: []const u8) StandardMemory {
        assert(rom.len >= 0x8000);
        assert(wram.len == 0x2000);
        assert(bootrom.len == 0x100);
        var m = std.mem.zeroInit(StandardMemory, .{
            .PPU = ppu,
            .CPU = cpu,
            .ROM = rom,
            .WRAM = wram,
            .memory = .{ .vtbl = &vtbl },
        });
        @memcpy(&m.BOOT, bootrom);
        @memset(&m.IOREG, 0);
        return m;
    }

    // TODO: really need to ditch this and use read/write callbacks for different
    //  sections, because the behaviour of attempting to read/write depends on
    //  internal state. for example, the ROM should return all 1-bits when there
    //  is no cartridge inserted, which affects how the boot sequence looks
    inline fn map(self: *StandardMemory, addr: u16) ?*u8 {
        return switch (addr) {
            // ROM/BOOT
            0x0000...0x00FF => if (self.IOREG[0x50] & 0x01 > 0) &self.ROM[addr] else &self.BOOT[addr],
            0x0100...0x3FFF => &self.ROM[addr],
            0x4000...0x7FFF => &self.ROM[addr], // TODO: MBC
            // VRAM
            0x8000...0x9FFF => &self.PPU.vram[addr & 0x1FFF], // TODO: use PPU-based accessor
            // External RAM
            //0xA000...0xBFFF => // external RAM (cartridge)
            // Work RAM
            0xC000...0xDFFF => &self.WRAM[addr & 0x1FFF],
            // Echo RAM
            0xE000...0xFDFF => &self.WRAM[addr & 0x1FFF], // Echo RAM
            // object attribute memory
            0xFE00...0xFE9F => &self.PPU.oam[addr - 0xFE00], // TODO: use PPU-based accessor
            // "not usable" memory
            0xFEA0...0xFEFF => null, // FIXME: check if there is any special behaviour needed here
            // IO, HRAM, IER
            0xFF00 => null, // TODO: impl joypad
            0xFF01...0xFF3F => &self.IOREG[addr & 0xFF],
            0xFF40 => &self.PPU.LCDC,
            0xFF41 => &self.PPU.STAT,
            0xFF42 => &self.PPU.SCY,
            0xFF43 => &self.PPU.SCX,
            0xFF44 => &self.PPU.LY,
            0xFF45 => &self.PPU.LYC,
            0xFF46 => &self.IOREG[addr & 0xFF], // TODO: OAM DMA
            0xFF47 => &self.PPU.BGP,
            0xFF48 => &self.PPU.OBP0,
            0xFF49 => &self.PPU.OBP1,
            0xFF4A => &self.PPU.WY,
            0xFF4B => &self.PPU.WX,
            0xFF4C...0xFFFE => &self.IOREG[addr & 0xFF],
            0xFFFF => &self.CPU.IE, // FIXME: confirm this is actually correct
            else => panic("memory region mapping not implemented ({X:0>4})", .{addr}),
        };
    }

    fn write(m: *Memory, addr: u16, value: u8) void {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("memory", m));
        if (self.map(addr)) |p| p.* = value;
    }

    fn read(m: *Memory, addr: u16) u8 {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("memory", m));
        return if (self.map(addr)) |p| p.* else 0xFF;
    }
};

//------------------------------------------------------------------------------

pub const FlatMemory = struct {
    RAM: []u8,
    memory: Memory,

    const vtbl: VTable = .{
        .read = FlatMemory.read,
        .write = FlatMemory.write,
    };

    pub fn init(ram: []u8) FlatMemory {
        assert(ram.len == 0x10000);
        @memset(ram, 0);
        return .{
            .RAM = ram,
            .memory = .{ .vtbl = &vtbl },
        };
    }

    fn write(m: *Memory, addr: u16, value: u8) void {
        const self: *FlatMemory = @alignCast(@fieldParentPtr("memory", m));
        self.RAM[addr] = value;
    }

    fn read(m: *Memory, addr: u16) u8 {
        const self: *FlatMemory = @alignCast(@fieldParentPtr("memory", m));
        return self.RAM[addr];
    }
};
