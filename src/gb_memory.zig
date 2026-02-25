//! memory mapping interface
//!
//! primary purpose of making this an interface is to facilitate testability
const Memory = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

const Processor = @import("gb_processor.zig");
const PPU = @import("gb_ppu.zig");
const Cart = @import("gb_cart.zig");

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

pub const BusIO = struct {
    vtbl: *const BusIOVTable,

    pub const BusIOVTable = struct {
        read: *const fn (m: *BusIO, addr: u16) u8,
        write: *const fn (m: *BusIO, addr: u16, value: u8) void,
    };
};

pub const StandardMemory = struct {
    memory: Memory,
    bus: BusIO,

    CPU: *Processor,
    PPU: *PPU,
    Cart: *Cart,
    WRAM: []u8,
    BOOT: []const u8,
    IOREG: [0x100]u8, // IO, HRAM, IER

    pub fn init(cpu: *Processor, ppu: *PPU, cart: *Cart, wram: []u8, boot: []const u8) StandardMemory {
        assert(wram.len == 0x2000);
        assert(boot.len == 0x100);
        return std.mem.zeroInit(StandardMemory, .{
            .CPU = cpu,
            .PPU = ppu,
            .Cart = cart,
            .WRAM = wram,
            .BOOT = boot,
            .IOREG = std.mem.zeroes([0x100]u8),
            .memory = .{ .vtbl = &MemoryVtbl },
            .bus = .{ .vtbl = &FallbackBusIOVtbl },
        });
    }

    const MemoryVtbl: VTable = .{
        .read = StandardMemory.read,
        .write = StandardMemory.write,
    };

    fn read(m: *Memory, addr: u16) u8 {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("memory", m));
        return if (self.map(addr)) |bus| bus.vtbl.read(bus, addr) else 0xFF;
    }

    fn write(m: *Memory, addr: u16, value: u8) void {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("memory", m));
        return if (self.map(addr)) |bus| bus.vtbl.write(bus, addr, value);
    }

    // NOTE: component-owned bus handlers are responsible for converting the
    //  address to the local range
    inline fn map(self: *StandardMemory, addr: u16) ?*BusIO {
        return switch (addr) {
            0x0000...0x00FF => if (self.IOREG[0x50] & 0x01 > 0) &self.Cart.bus else &self.bus,
            0x0100...0x7FFF => &self.Cart.bus,
            else => &self.bus,
        };
    }

    // NOTE: fallback/internal_* now used only in interim while converting usage
    //  to component-owned memory bus handlers; this should eventually morph into
    //  the handler for "motherboard-owned" stuff

    const FallbackBusIOVtbl: BusIO.BusIOVTable = .{
        .read = StandardMemory.internal_read,
        .write = StandardMemory.internal_write,
    };

    fn internal_read(b: *BusIO, addr: u16) u8 {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("bus", b));

        if (addr < 0x100) return self.BOOT[addr];
        return if (self.internal_map(addr)) |p| p.* else 0xFF;
    }

    fn internal_write(b: *BusIO, addr: u16, value: u8) void {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("bus", b));

        if (addr < 0x100) return;
        if (self.internal_map(addr)) |p| p.* = value;
    }

    // TODO: really need to ditch this and use read/write callbacks for different
    //  sections, because the behaviour of attempting to read/write depends on
    //  internal state. for example, the ROM should return all 1-bits when there
    //  is no cartridge inserted, which affects how the boot sequence looks
    inline fn internal_map(self: *StandardMemory, addr: u16) ?*u8 {
        return switch (addr) {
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
            0xFFFF => &self.CPU.IE, // FIXME: confirm mapping direct to cpu reg is actually correct
            // implemented elsewhere
            0x0000...0x00FF, // ROM/BOOT
            0x0100...0x3FFF, // ROM BANK0
            0x4000...0x7FFF, // ROM BANKx
            => panic("memory region fallback mapping illegal ({X:0>4})", .{addr}),
            else => panic("memory region mapping not implemented ({X:0>4})", .{addr}),
        };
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
