//! memory mapping interface
//!
//! primary purpose of making this an interface is to facilitate testability
const Memory = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

const Processor = @import("gb_processor.zig");
const PPU = @import("gb_ppu.zig");
const APU = @import("gb_apu.zig");
const Timer = @import("gb_timer.zig");
const Cart = @import("gb_cart.zig");
const Joypad = @import("gb_joypad.zig");

vtbl: *const VTable,

// t-cycle tick
pub inline fn tick(self: *Memory) void {
    self.vtbl.tick(self);
}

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
    tick: *const fn (m: *Memory) void,
    read: *const fn (m: *Memory, addr: u16) u8,
    write: *const fn (m: *Memory, addr: u16, value: u8) void,

    pub const NullVtbl = VTable{
        .tick = null_tick,
        .read = null_read,
        .write = null_write,
    };

    fn null_tick(_: *Memory) void {}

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
    timer: usize,

    CPU: *Processor,
    PPU: *PPU,
    APU: *APU,
    Timer: *Timer,
    Joypad: *Joypad,
    Cart: *Cart,
    WRAM: []u8,
    BOOT: []const u8,

    OAM: [0xA0]u8,
    IOREG: [0x100]u8, // IO, HRAM, IER
    DMA: u8,
    DMA_timer: u16,
    DMA_queued: bool,

    pub fn init(cpu: *Processor, ppu: *PPU, apu: *APU, timer: *Timer, joypad: *Joypad, cart: *Cart, wram: []u8, boot: []const u8) StandardMemory {
        assert(wram.len == 0x2000);
        assert(boot.len == 0x100);
        return StandardMemory{
            .memory = .{ .vtbl = &MemoryVtbl },
            .bus = .{ .vtbl = &FallbackBusIOVtbl },
            .timer = 0,
            .CPU = cpu,
            .PPU = ppu,
            .APU = apu,
            .Timer = timer,
            .Joypad = joypad,
            .Cart = cart,
            .WRAM = wram,
            .BOOT = boot,
            .IOREG = std.mem.zeroes([0x100]u8),
            .OAM = std.mem.zeroes([0xA0]u8),
            .DMA = 0,
            .DMA_timer = 0,
            .DMA_queued = false,
        };
    }

    const MemoryVtbl: VTable = .{
        .tick = StandardMemory.tick,
        .read = StandardMemory.read,
        .write = StandardMemory.write,
    };

    fn tick(m: *Memory) void {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("memory", m));

        self.timer += 1;

        self.DMA_timer -|= 1;
        if (self.timer % 4 == 0 and self.DMA_queued) { // DMA is delayed by 1 m-cycle
            self.DMA_queued = false;
            self.DMA_timer = 160 * 4; // t-cycles remaining where DMA blocks normal memory access
            const source = @as(u16, self.DMA) << 8;
            for (0..160) |i| self.OAM[i] = self.memory.read(source + @as(u16, @truncate(i)));
        }

        self.Timer.tick();
        self.Cart.tick();
        self.PPU.tick();
        self.APU.tick();
    }

    fn read(m: *Memory, addr: u16) u8 {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("memory", m));
        const bus = self.map(addr);
        return bus.vtbl.read(bus, addr);
    }

    fn write(m: *Memory, addr: u16, value: u8) void {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("memory", m));
        const bus = self.map(addr);
        bus.vtbl.write(bus, addr, value);
    }

    // NOTE: component-owned bus handlers are responsible for converting the
    //  address to the local range
    inline fn map(self: *StandardMemory, addr: u16) *BusIO {
        return switch (addr) {
            0x0000...0x00FF => if (self.IOREG[0x50] & 0x01 > 0) &self.Cart.bus else &self.bus, // ROM/BOOT
            0x0100...0x7FFF => &self.Cart.bus, // ROM
            0xA000...0xBFFF => &self.Cart.bus, // SRAM
            0x8000...0x9FFF => &self.PPU.bus, // VRAM
            0xFE00...0xFE9F => &self.bus, // OAM
            0xFF00 => &self.Joypad.bus, // JOYP/P1
            0xFF04...0xFF07 => &self.Timer.bus, // DIV/Timer
            0xFF10...0xFF26 => &self.APU.bus, // APU Registers
            0xFF30...0xFF3F => &self.APU.bus, // APU Wave RAM
            0xFF40...0xFF45 => &self.PPU.bus, // PPU/LCD Registers
            0xFF46 => &self.bus, // OAM DMA managed directly on memory bus
            0xFF47...0xFF4B => &self.PPU.bus, // PPU/LCD Registers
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

        return switch (addr) {
            0x0000...0x00FF => self.BOOT[addr],
            0xFF46 => self.DMA,
            else => if (self.internal_map(addr)) |p| p.* else 0xFF,
        };
    }

    fn internal_write(b: *BusIO, addr: u16, value: u8) void {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("bus", b));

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
    inline fn internal_map(self: *StandardMemory, addr: u16) ?*u8 {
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
            0xFFFF => &self.CPU.IE, // FIXME: confirm mapping direct to cpu reg is actually correct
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
};

//------------------------------------------------------------------------------

// TODO: move to single-step test runner?
pub const FlatMemory = struct {
    RAM: []u8,
    memory: Memory,

    const vtbl: VTable = .{
        .tick = VTable.null_tick,
        .read = FlatMemory.read,
        .write = FlatMemory.write,
    };

    pub fn init(ram: []u8) FlatMemory {
        assert(ram.len == 0x10000);
        @memset(ram, 0);
        ram[0xFF00] = 0xFF; // make sure input isn't always triggering
        return .{
            .RAM = ram,
            .memory = .{ .vtbl = &vtbl },
        };
    }

    fn read(m: *Memory, addr: u16) u8 {
        const self: *FlatMemory = @alignCast(@fieldParentPtr("memory", m));
        return self.RAM[addr];
    }

    fn write(m: *Memory, addr: u16, value: u8) void {
        const self: *FlatMemory = @alignCast(@fieldParentPtr("memory", m));
        self.RAM[addr] = value;
    }
};

//------------------------------------------------------------------------------

test {
    std.testing.refAllDecls(Memory);
}
