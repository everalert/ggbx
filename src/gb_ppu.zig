//! pixel processing unit
//!
//! emulation of the PPU exclusive of the LCD. it does not render pixels directly,
//! but instead provides an interface for LCD/rendering functionality, and can be
//! used to drive external framebuffer/swapchain timing via callbacks.
const PPU = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

vtbl: *const VTable,
vram: []u8,
oam: []u8,
state: State,
hclock: u16, // scanline t-cycles

LCDC: u8,
STAT: u8,
SCY: u8,
SCX: u8,
LY: u8,
LX: u8,
LYC: u8,
WY: u8,
WX: u8,
BGP: u8,
OBP0: u8,
OBP1: u8,

pub fn init(vram: []u8, oam: []u8, vtbl: *const VTable) PPU {
    assert(vram.len == 0x2000);
    assert(oam.len == 0xA0);
    //@memset(vram, 0);
    //@memset(oam, 0);
    return std.mem.zeroInit(PPU, .{
        .vram = vram,
        .oam = oam,
        .vtbl = vtbl,
        .state = .OAMSearch, // FIXME: confirm this is starting state
    });
}

// t-cycle tick
pub fn tick(self: *PPU) void {
    self.hclock = (self.hclock + 1) % 456;

    if (self.hclock == 0)
        self.LY = (self.LY + 1) % 154;

    self.state = st: switch (self.state) {
        .OAMSearch => {
            if (self.hclock == 80) continue :st .PixelTransfer;
            break :st .OAMSearch;
        },
        .PixelTransfer => {
            if (self.LX % 160 == 0) {
                //assert(self.hclock >= 252);
                //assert(self.hclock < 370);
                self.LX = 0;
                continue :st .HBlank;
            }
            self.LX += 1;
            break :st .PixelTransfer;
        },
        .HBlank => {
            if (self.hclock == 0) continue :st if (self.LY == 144) .VBlank else .OAMSearch;
            break :st .HBlank;
        },
        .VBlank => {
            if (self.hclock == 0 and self.LY == 0) continue :st .OAMSearch;
            break :st .VBlank;
        },
    };
}

pub const State = enum {
    OAMSearch,
    PixelTransfer,
    HBlank,
    VBlank,
};

pub const VTable = struct {
    cb_hblank: *const fn (ppu: *PPU) void,
    cb_vblank: *const fn (ppu: *PPU) void,
    cb_pixel_transfer: *const fn (ppu: *PPU) void,
    cb_oam_search: *const fn (ppu: *PPU) void,

    pub const NullVtbl: VTable = .{
        .cb_hblank = null_vtbl_fn,
        .cb_vblank = null_vtbl_fn,
        .cb_pixel_transfer = null_vtbl_fn,
        .cb_oam_search = null_vtbl_fn,
    };

    fn null_vtbl_fn(_: *PPU) void {}
};

// TODO: make it functionally inert, not just a memory filler
var NullVRAM = std.mem.zeroes([0x2000]u8);
var NullOAM = std.mem.zeroes([0xA0]u8);
pub var NullPPU: PPU = .init(&NullVRAM, &NullOAM, &VTable.NullVtbl);
