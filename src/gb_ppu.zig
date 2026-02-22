//! pixel processing unit
//!
//! emulation of the PPU exclusive of the renderer/framebuffer. it does not render
//! pixels directly, but instead provides an interface for rendering functionality,
//! and can be used to drive external framebuffer/swapchain timing via callbacks.
const PPU = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

vtbl: *const VTable,
vram: []u8,
oam: []u8,
hclock: u16, // scanline t-cycles, aka 'dots'

line_state: LineState,

fetch_state: FetchState,
fetch_clock: u16,
fetch_data: u16,
fetch_tile_offset: u16,
fetch_tmap_offset: u16,
fetch_tile_id: u16,
fifo_bg: PixelFifo, // background
fifo_ob: PixelFifo, // object/sprite

bmap: []u8, // background map, slice in vram
tmap: []u8, // tilemap, slice in vram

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

const LineState = enum { OAMSearch, PixelTransfer, HBlank, VBlank };

const FetchState = enum { GetTile, GetDataL, GetDataH, Push };

const PixelFifo = struct {
    pixels: [16]u8,
    head: u4,
    len: u4,

    pub fn reset(self: *PixelFifo) void {
        self.head = 0;
        self.len = 0;
    }

    pub fn pop_one(self: *PixelFifo) u8 {
        assert(self.len > 8);
        defer self.head +%= 1;
        defer self.len -= 1;
        return self.pixels[self.head];
    }

    pub fn push_row(self: *PixelFifo, pixels: *[8]u8) void {
        assert(self.len <= 8);
        for (0..8) |i| self.pixels[self.head +% self.len +% i] = pixels[i];
        self.len += 8;
    }
};

pub const VTable = struct {
    put_pixel: *const fn (ppu: *PPU, x: u8, y: u8, rgb: u24) void,
    cb_hblank: *const fn (ppu: *PPU) void,
    cb_vblank: *const fn (ppu: *PPU) void,
    cb_pixel_transfer: *const fn (ppu: *PPU) void,
    cb_oam_search: *const fn (ppu: *PPU) void,

    pub const NullVtbl: VTable = .{
        .put_pixel = null_put_pixel,
        .cb_hblank = null_cb,
        .cb_vblank = null_cb,
        .cb_pixel_transfer = null_cb,
        .cb_oam_search = null_cb,
    };

    fn null_cb(_: *PPU) void {}
    fn null_put_pixel(_: *PPU, _: u8, _: u8, _: u24) void {}
};

//------------------------------------------------------------------------------

pub fn init(vram: []u8, oam: []u8, vtbl: *const VTable) PPU {
    assert(vram.len == 0x2000);
    assert(oam.len == 0xA0);
    //@memset(vram, 0);
    //@memset(oam, 0);
    return std.mem.zeroInit(PPU, .{
        .vram = vram,
        .oam = oam,
        .vtbl = vtbl,
        .line_state = .OAMSearch,
        .fetch_state = .Start,
        .bmap = vram[0x0000..0x1000], // TODO: set state at runtime based on PPU state
        .tmap = vram[0x1800..0x1C00], // TODO: set state at runtime based on PPU state
    });
}

// t-cycle tick
pub fn tick(self: *PPU) void {
    // FIXME: doing it like this means the first t-cycle will skip h-clock 0
    self.hclock = (self.hclock + 1) % 456;

    if (self.hclock == 0)
        self.LY = (self.LY + 1) % 154;

    self.line_state = st: switch (self.line_state) {
        .OAMSearch => {
            if (self.hclock == 80) continue :st self.line_transition_pixel_transfer();
            break :st .OAMSearch;
        },
        .PixelTransfer => {
            if (self.LX % 160 == 0) continue :st self.line_transition_hblank();
            self.fifo_push();
            self.fifo_fetch();
            break :st .PixelTransfer;
        },
        .HBlank => {
            if (self.hclock == 0) {
                if (self.LY == 144) continue :st self.line_transition_vblank();
                continue :st self.line_transition_oam_search();
            }
            break :st .HBlank;
        },
        .VBlank => {
            if (self.hclock == 0 and self.LY == 0)
                continue :st self.line_transition_oam_search();
            break :st .VBlank;
        },
    };
}

inline fn line_transition_oam_search(self: *PPU) LineState {
    self.vtbl.cb_oam_search(self);
    return .OAMSearch;
}

inline fn line_transition_pixel_transfer(self: *PPU) LineState {
    self.fetch_state = .GetTile;
    self.fetch_clock = 0;
    self.fetch_data = 0;
    self.fetch_tile_offset = self.LY % 8;
    self.fetch_tmap_offset = (self.LY / 8) * 32;
    self.vtbl.cb_pixel_transfer(self);
    return .PixelTransfer;
}

inline fn line_transition_hblank(self: *PPU) LineState {
    //assert(self.hclock >= 252);
    //assert(self.hclock < 370);
    self.LX = 0;
    self.vtbl.cb_hblank(self);
    return .HBlank;
}

inline fn line_transition_vblank(self: *PPU) LineState {
    self.vtbl.cb_vblank(self);
    return .VBlank;
}

//------------------------------------------------------------------------------
// PIXEL FIFO

// FIXME: actually process pixels properly instead of hardcoding background tile usage

fn fifo_push(self: *PPU) void {
    if (self.fifo_bg.len <= 8) return;
    defer self.LX += 1;

    // NOTE: assumes "pixel" is just a u2 index, need to actually process for reals
    const pixel = self.fifo_bg.pop_one();
    const colors = [_]u24{ 0x000000, 0x555555, 0xAAAAAA, 0xFFFFFF };
    const color = colors[@as(u2, @truncate(pixel))];
    self.vtbl.put_pixel(self, self.LX, self.LY, color);
}

fn fifo_fetch(self: *PPU) void {
    defer self.fetch_clock += 1;

    // fetch takes 2 t-cycles per iteration
    if (self.fetch_state != .Start and self.fetch_clock % 2 != 0) return;

    self.fetch_state = st: switch (self.fetch_state) {
        .GetTile => {
            self.fetch_tile_id = self.tmap[self.fetch_tmap_offset + self.fetch_tile_offset];
            break :st .GetDataL;
        },
        .GetDataL => {
            self.fetch_data = self.bmap[self.fetch_tile_id * 16 + self.fetch_tile_offset * 2];
            break :st .GetDataH;
        },
        .GetDataH => {
            self.fetch_data |= @as(u16, self.bmap[self.fetch_tile_id * 16 + self.fetch_tile_offset * 2]) << 8;
            continue :st .Push; // immediately attempt to push
        },
        .Push => {
            // wait if not enough space
            if (self.fifo_bg.len > 8) break :st .Push;

            // https://graphics.stanford.edu/~seander/bithacks.html#Interleave64bitOps
            const x: u64 = self.fetch_data & 0x00FF;
            const y: u64 = self.fetch_data >> 8;
            var interleaved =
                ((x * 0x0101010101010101 & 0x8040201008040201) * 0x0102040810204081 >> 49) & 0x5555 |
                ((y * 0x0101010101010101 & 0x8040201008040201) * 0x0102040810204081 >> 48) & 0xAAAA;

            var pixels: [8]u8 = undefined;
            for (0..8) |i| {
                pixels[i] = @truncate(interleaved & 0x0003);
                interleaved >>= 2;
            }
            self.fifo_bg.push_row(&pixels);

            break :st .GetTile;
        },
    };
}

//------------------------------------------------------------------------------

// TODO: make it functionally inert, not just a memory filler
var NullVRAM = std.mem.zeroes([0x2000]u8);
var NullOAM = std.mem.zeroes([0xA0]u8);
pub var NullPPU: PPU = .init(&NullVRAM, &NullOAM, &VTable.NullVtbl);
