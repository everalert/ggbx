//! memory mapping interface
//!
//! primary purpose of making this an interface is to facilitate testability
const Memory = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

vtbl: *const VTable,

pub inline fn read(self: *Memory, addr: u16) u8 {
    return self.vtbl.read(self, addr);
}

pub inline fn write(self: *Memory, addr: u16, value: u8) void {
    self.vtbl.write(self, addr, value);
}

pub const VTable = struct {
    read: *const fn (m: *Memory, addr: u16) u8,
    write: *const fn (m: *Memory, addr: u16, value: u8) void,
};

pub const StandardMemory = struct {
    ROM: []u8,
    WRAM: []u8,
    VRAM: []u8,
    BOOT: [0x100]u8,
    IOREG: [0x100]u8, // IO, HRAM, IER
    memory: Memory,

    const vtbl: VTable = .{
        .read = StandardMemory.read,
        .write = StandardMemory.write,
    };

    pub fn init(rom: []u8, wram: []u8, vram: []u8, bootrom: []const u8) StandardMemory {
        assert(rom.len == 0x4000);
        assert(wram.len == 0x2000);
        assert(vram.len == 0x2000);
        assert(bootrom.len == 0x100);
        var m = std.mem.zeroInit(StandardMemory, .{
            .ROM = rom,
            .WRAM = wram,
            .VRAM = vram,
            .memory = .{ .vtbl = &vtbl },
        });
        @memcpy(&m.BOOT, bootrom);
        @memset(m.ROM, 0);
        @memset(m.WRAM, 0);
        @memset(m.VRAM, 0);
        return m;
    }

    inline fn map(self: *StandardMemory, addr: u16) *u8 {
        return switch (addr) {
            0x0000...0x00FF => if (self.IOREG[0x50] & 0x01 > 0) &self.ROM[addr] else &self.BOOT[addr],
            0x0100...0x3FFF => &self.ROM[addr],
            0x4000...0x7FFF => &self.ROM[addr], // TODO: MBC
            0x8000...0x9FFF => &self.VRAM[addr & 0x1FFF],
            //0xA000...0xBFFF => // external RAM (cartridge)
            0xC000...0xDFFF => &self.WRAM[addr & 0x1FFF],
            0xE000...0xFDFF => &self.WRAM[addr & 0x1FFF], // Echo RAM
            //0xFE00...0xFE9F => // object attribute memory
            //0xFEA0...0xFEFF => // "not usable" memory
            0xFF00...0xFFFF => &self.IOREG[addr & 0xFF], // IO, HRAM, IER
            else => panic("memory region mapping not implemented ({X:0>4})", .{addr}),
        };
    }

    fn write(m: *Memory, addr: u16, value: u8) void {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("memory", m));
        self.map(addr).* = value;
    }

    fn read(m: *Memory, addr: u16) u8 {
        const self: *StandardMemory = @alignCast(@fieldParentPtr("memory", m));
        return self.map(addr).*;
    }
};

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
