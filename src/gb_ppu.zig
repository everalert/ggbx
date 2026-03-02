//! pixel processing unit
//!
//! emulation of the PPU exclusive of the renderer/framebuffer. it does not render
//! pixels directly, but instead provides an interface for rendering functionality,
//! and can be used to drive external framebuffer/swapchain timing via callbacks.
const PPU = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

const Memory = @import("gb_memory.zig");
const BusIO = Memory.BusIO;
const BusIOVTable = Memory.BusIO.BusIOVTable;

vtbl: *const VTable,
bus: BusIO,

RAM: [0x2000]u8,
OAM: [40]Object,
R: [0x0C]u8,
LCDC: FlagLCDC,
STAT: FlagSTAT,
Enabled: bool,

LX: u8,
BGP: u8,
OBP: [2]u8,

hclock: u16, // scanline t-cycles, aka 'dots'
mode: Mode,
int_stat: bool,

fetch_state: FetchState,
fetch_mode: FetchMode,
fetch_clock: u16,
fetch_ob_fifo: PixelFifo, // object/sprite
fetch_ob_tile: u8,
fetch_ob_data: [2]u8,
fetch_ob_oam_data: [10]u8, // indices into OAM ([]Object)
fetch_ob_oam_data_used: [10]bool,
fetch_ob_oam_data_count: u8,
fetch_ob_oam_search_index: u8,
fetch_ob_oam_current: *Object,
fetch_ob_oam_current_discard: u3,
fetch_bg_fifo: PixelFifo, // background
fetch_bg_fifo_mode: BFifoMode,
fetch_bg_tile: u8,
fetch_bg_data: [2]u8,
fetch_shifter_x: u8,
fetch_bg_shifted_tiles: u8,
fetch_discard: u8,
frame_window_y: u8,
frame_window_y_seen: bool,

//pub const R_LCDC = 0;
//pub const R_STAT = 1;
pub const R_SCY = 2;
pub const R_SCX = 3;
pub const R_LY = 4;
pub const R_LYC = 5;
//pub const R_DMA = 6;
//pub const R_BGP = 7;
//pub const R_OBP0 = 8;
//pub const R_OBP1 = 9;
pub const R_WY = 10;
pub const R_WX = 11;

pub const COLOR_MAP = [_]u24{ 0xFFFFFF, 0xAAAAAA, 0x555555, 0x000000 };

const Mode = enum(u2) { HBlank = 0, VBlank = 1, OAMSearch = 2, PixelTransfer = 3 };
const FetchMode = enum(u1) { background, object };
const BFifoMode = enum(u1) { background, window };

const FetchState = enum { GetTile, GetDataL, GetDataH, Push };

// TODO: might be able to represent pixels here as a single u16, and then be able
// to push_row without a loop by doing a single bit rotate -> AND
const PixelFifo = struct {
    pixels: [16]u2,
    head: u4,
    len: u8,

    pub fn reset(self: *PixelFifo) void {
        self.head = 0;
        self.len = 0;
    }

    pub fn pop_one(self: *PixelFifo) u2 {
        //assert(self.len > 8);
        assert(self.len > 0);
        defer self.head +%= 1;
        defer self.len -= 1;
        return self.pixels[self.head];
    }

    pub fn push_row(self: *PixelFifo, pixels: u16, discard: u3) void {
        assert(self.len <= 8);
        defer self.len += @as(u8, 8) - discard;

        for (0..8) |i| {
            if (i < discard) continue;
            const pi: u4 = @truncate(i + self.head + self.len);
            self.pixels[pi] = @truncate(pixels >> @as(u4, @truncate((7 - i) * 2)));
        }
    }
};

const Object = packed struct(u32) {
    Y: u8,
    X: u8,
    Tile: u8,
    Attr: ObjectAttributes,

    const ObjectAttributes = packed struct(u8) {
        CGBPalette: u3,
        CGBBank: u1,
        DMGPalette: u1,
        FlipX: bool,
        FlipY: bool,
        BWPriority: bool,
    };

    pub fn format(self: Object, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("OBJ ", .{});
        try writer.print("X:{d:0>3} Y:{d:0>3} T:{d:0>3}", .{ self.X, self.Y, self.Tile });
        try writer.print(" Attr:{d}{d}{d}{d}{d}{d}", .{ self.Attr.CGBPalette, self.Attr.CGBBank, self.Attr.DMGPalette, @intFromBool(self.Attr.FlipX), @intFromBool(self.Attr.FlipY), @intFromBool(self.Attr.BWPriority) });
    }
};

// W=Window
// B=Background
// O=OBJ/Sprite
const FlagLCDC = packed struct(u8) {
    BWEnable: bool,
    OEnable: bool,
    OSize: u1,
    BTileMap: u1,
    BWAddressingMode: u1,
    WEnable: bool,
    WTileMap: u1,
    Enable: bool,

    const init: FlagLCDC = @bitCast(@as(u8, 0));
};

const FlagSTAT = packed struct(u8) {
    Mode: u2,
    LYC: bool,
    SelectMode0: bool,
    SelectMode1: bool,
    SelectMode2: bool,
    SelectLYC: bool,
    _: u1,

    const init: FlagSTAT = @bitCast(@as(u8, 0));
};

fn stat_get(self: *PPU) FlagSTAT {
    self.STAT.LYC = self.R[R_LY] == self.R[R_LYC];
    self.STAT.Mode = @intFromEnum(self.mode) * @intFromBool(self.Enabled);
    return self.STAT;
}

fn stat_write(self: *PPU, value: u8) void {
    self.STAT = @bitCast(value & 0b01111000);
}

pub const VTable = struct {
    put_pixel: *const fn (ppu: *PPU, x: u8, y: u8, rgb: u24) void,
    send_irq_vblank: *const fn (ppu: *PPU) void,
    send_irq_stat: *const fn (ppu: *PPU) void,
    cb_hblank: *const fn (ppu: *PPU) void,
    cb_vblank: *const fn (ppu: *PPU) void,
    cb_pixel_transfer: *const fn (ppu: *PPU) void,
    cb_oam_search: *const fn (ppu: *PPU) void,

    pub const NullVtbl: VTable = .{
        .put_pixel = null_put_pixel,
        .send_irq_vblank = null_cb,
        .send_irq_stat = null_cb,
        .cb_hblank = null_cb,
        .cb_vblank = null_cb,
        .cb_pixel_transfer = null_cb,
        .cb_oam_search = null_cb,
    };

    pub fn null_cb(_: *PPU) void {}
    pub fn null_put_pixel(_: *PPU, _: u8, _: u8, _: u24) void {}
};

//------------------------------------------------------------------------------

pub fn init(vtbl: *const VTable) PPU {
    return PPU{
        .R = std.mem.zeroes([0xC]u8),
        .RAM = std.mem.zeroes([0x2000]u8),
        .OAM = std.mem.zeroes([40]Object),
        .LCDC = .init,
        .STAT = .init,
        .Enabled = true,
        .vtbl = vtbl,
        .bus = .{ .vtbl = &BusVtbl },
        .LX = 0,
        .BGP = 0,
        .OBP = .{ 0, 0 },
        .hclock = 0,
        .mode = .OAMSearch,
        .int_stat = false,
        .fetch_state = .GetTile,
        .fetch_mode = .background,
        .fetch_clock = 0,
        .fetch_discard = 0,
        .fetch_shifter_x = 0,
        .fetch_bg_data = .{ 0, 0 },
        .fetch_bg_tile = 0,
        .fetch_bg_fifo = std.mem.zeroInit(PixelFifo, .{}),
        .fetch_bg_fifo_mode = .background,
        .fetch_bg_shifted_tiles = 0,
        .fetch_ob_fifo = std.mem.zeroInit(PixelFifo, .{}),
        .fetch_ob_tile = 0,
        .fetch_ob_data = .{ 0, 0 },
        .fetch_ob_oam_data = std.mem.zeroes([10]u8),
        .fetch_ob_oam_data_used = std.mem.zeroes([10]bool),
        .fetch_ob_oam_data_count = 0,
        .fetch_ob_oam_search_index = 0,
        .fetch_ob_oam_current = undefined,
        .fetch_ob_oam_current_discard = 0,
        .frame_window_y = 0,
        .frame_window_y_seen = false,
    };
}

// t-cycle tick
pub fn tick(self: *PPU) void {
    defer {
        self.hclock = (self.hclock + 1) % 456;
        if (self.hclock == 0)
            self.R[R_LY] = (self.R[R_LY] + 1) % 154;
    }

    const stat = self.stat_get();
    const new_int_stat: bool = (stat.SelectLYC and stat.LYC) or
        (stat.SelectMode0 and stat.Mode == 0) or
        (stat.SelectMode1 and stat.Mode == 1) or
        (stat.SelectMode2 and stat.Mode == 2);
    if (self.int_stat != new_int_stat and new_int_stat)
        self.vtbl.send_irq_stat(self);
    self.int_stat = new_int_stat;

    self.mode = st: switch (self.mode) {
        .HBlank => { // MODE 0
            if (self.hclock == 0) {
                if (self.R[R_LY] == 144) continue :st self.line_transition_vblank();
                continue :st self.line_transition_oam_search();
            }
            break :st .HBlank;
        },
        .VBlank => { // MODE 1
            if (self.hclock == 0 and self.R[R_LY] == 0) {
                self.frame_window_y = 0;
                self.frame_window_y_seen = false;
                continue :st self.line_transition_oam_search();
            }
            break :st .VBlank;
        },
        .OAMSearch => { // MODE 2
            if (self.fetch_ob_oam_search_index == 40) continue :st self.line_transition_pixel_transfer();
            if (self.hclock % 2 == 0) break :st .OAMSearch; // one check every 2 t-cycles
            defer self.fetch_ob_oam_search_index += 1;
            const obj = &self.OAM[self.fetch_ob_oam_search_index];
            const y1 = self.R[R_LY] + 16;
            if (self.fetch_ob_oam_data_count < 10 and obj.X > 0 and
                y1 >= obj.Y and y1 < obj.Y + (@as(u8, 8) << self.LCDC.OSize))
            {
                defer self.fetch_ob_oam_data_count += 1;
                self.fetch_ob_oam_data[self.fetch_ob_oam_data_count] = self.fetch_ob_oam_search_index;
            }

            break :st .OAMSearch;
        },
        .PixelTransfer => { // MODE 3
            if (self.LX > 0 and self.LX % 160 == 0) continue :st self.line_transition_hblank();
            self.fifo_push();
            self.fifo_fetch();
            break :st .PixelTransfer;
        },
    };
}

fn line_transition_oam_search(self: *PPU) Mode {
    // WY=LY condition only checked each line at start of OAM search
    self.frame_window_y_seen |= self.R[R_LY] == self.R[R_WY];

    self.fetch_ob_oam_data_used = std.mem.zeroes([10]bool);
    self.fetch_ob_oam_data_count = 0;
    self.fetch_ob_oam_search_index = 0;
    //self.fetch_ob_oam_current = undefined;
    //self.fetch_ob_oam_current_discard = 0;

    self.vtbl.cb_oam_search(self);
    return .OAMSearch;
}

fn line_transition_pixel_transfer(self: *PPU) Mode {
    assert(self.hclock == 80);
    self.vtbl.cb_pixel_transfer(self);
    return .PixelTransfer;
}

fn line_transition_hblank(self: *PPU) Mode {
    assert(self.hclock >= 252);
    assert(self.hclock < 370);
    if (self.fetch_bg_fifo_mode == .window) self.frame_window_y += 1;
    self.fetch_bg_reset(.background);
    self.fetch_bg_shifted_tiles = 0;
    self.fetch_ob_fifo.reset();
    //self.fetch_ob_fifo.push_row(0, 0);
    self.fetch_shifter_x = 0;
    self.fetch_state = .GetTile;
    self.fetch_mode = .background;
    self.fetch_clock = 0;
    self.fetch_discard = self.R[R_SCX] % 8;
    self.LX = 0;
    self.vtbl.cb_hblank(self);
    return .HBlank;
}

fn line_transition_vblank(self: *PPU) Mode {
    self.vtbl.send_irq_vblank(self);
    self.vtbl.cb_vblank(self);
    return .VBlank;
}

//------------------------------------------------------------------------------
// PIXEL FIFO

fn fifo_push(self: *PPU) void {
    if (self.fetch_bg_fifo.len <= 8) return;
    if (self.fetch_mode == .object) return;

    if (self.fetch_discard > 0) {
        self.fetch_discard -= 1;
        _ = self.fetch_bg_fifo.pop_one();
        return;
    }

    const px_bg: u3 = self.fetch_bg_fifo.pop_one();
    const px_ob: u3 = if (self.fetch_ob_fifo.len > 0) self.fetch_ob_fifo.pop_one() else 0;
    const use_bg = (px_ob == 0) or (self.fetch_ob_oam_current.Attr.BWPriority and self.LCDC.BWEnable);

    if (use_bg) {
        const ci = if (self.LCDC.BWEnable) (self.BGP >> (px_bg * 2)) & 0b11 else 0;
        self.vtbl.put_pixel(self, self.LX, self.R[R_LY], COLOR_MAP[ci]);
    } else {
        const ci = (self.OBP[self.fetch_ob_oam_current.Attr.DMGPalette] >> (px_ob * 2)) & 0b11;
        self.vtbl.put_pixel(self, self.LX, self.R[R_LY], COLOR_MAP[ci]);
    }

    self.LX += 1;
    self.fetch_shifter_x += 1;

    if (self.fetch_bg_fifo_mode == .background) {
        const cond_enable = self.LCDC.WEnable;
        const cond_y = self.frame_window_y_seen;
        const cond_x = self.fetch_shifter_x + 7 >= self.R[R_WX];
        if (cond_enable and cond_x and cond_y) {
            self.fetch_bg_shifted_tiles = 0;
            self.fetch_shifter_x = 0;
            self.fetch_state = .GetTile;
            self.fetch_bg_reset(.window);
        }
    }
}

fn fifo_fetch(self: *PPU) void {
    defer self.fetch_clock += 1;
    if (self.fetch_clock % 2 == 0) return; // fetch takes 2 t-cycles per iteration

    self.fetch_mode = mode: switch (self.fetch_mode) {
        .object => {
            self.fetch_state = st: switch (self.fetch_state) {
                .GetTile => {
                    self.fetch_ob_tile = self.fetch_ob_oam_current.Tile;
                    break :st .GetDataL;
                },
                .GetDataL => {
                    const offset = self.tile_offset_ob();
                    self.fetch_ob_data[0] = self.RAM[offset];
                    break :st .GetDataH;
                },
                .GetDataH => {
                    const offset = self.tile_offset_ob();
                    self.fetch_ob_data[1] = self.RAM[offset + 1];
                    continue :st .Push; // immediately attempt to push
                },
                .Push => {
                    // wait if not enough space
                    if (self.fetch_ob_fifo.len > 8) break :st .Push;

                    // TODO: x-flip, y-flip, only pushing number of pixels visible
                    const flip_x = self.fetch_ob_oam_current.Attr.FlipX;
                    const a = if (flip_x) @bitReverse(self.fetch_ob_data[0]) else self.fetch_ob_data[0];
                    const b = if (flip_x) @bitReverse(self.fetch_ob_data[1]) else self.fetch_ob_data[1];
                    const pixels = interleave_u8(a, b);
                    self.fetch_ob_fifo.push_row(pixels, self.fetch_ob_oam_current_discard);

                    self.fetch_state = .GetTile;
                    break :mode .background;
                },
            };
            break :mode .object;
        },
        .background => {
            if (self.fetch_check_object_drawable()) {
                self.fetch_state = .GetTile;
                continue :mode .object;
            }

            self.fetch_state = st: switch (self.fetch_state) {
                .GetTile => {
                    const offset = self.tilemap_offset_bg();
                    self.fetch_bg_tile = self.RAM[offset];
                    break :st .GetDataL;
                },
                .GetDataL => {
                    const offset = self.tile_offset_bg();
                    self.fetch_bg_data[0] = self.RAM[offset];
                    break :st .GetDataH;
                },
                .GetDataH => {
                    const offset = self.tile_offset_bg();
                    self.fetch_bg_data[1] = self.RAM[offset + 1];
                    continue :st .Push; // immediately attempt to push
                },
                .Push => {
                    // wait if not enough space
                    if (self.fetch_bg_fifo.len > 8) break :st .Push;

                    const pixels = interleave_u8(self.fetch_bg_data[0], self.fetch_bg_data[1]);
                    self.fetch_bg_fifo.push_row(pixels, 0);
                    self.fetch_bg_shifted_tiles += 1;

                    break :st .GetTile;
                },
            };
            break :mode .background;
        },
    };
}

// TODO: precalc this and cache needed LX during transition to pixel transfer
// TODO: check if this actually can be cached (i.e. whether you can trust the
//  result won't change mid-scanline), also whether there's any point to with
//  respect to how the actually selected object is decided during GetTile
// TODO: sort object buffer by x-coordinate at start of pixel transfer, making
//  sure to preserve the OAM order in the case of matching x-coordinates, and
//  maintain an index that skips expired objects
/// checks for drawable objects at the current x-coordinate if the object buffer
/// and returns whether any were found, and updates
fn fetch_check_object_drawable(self: *PPU) bool {
    if (!self.LCDC.OEnable) return false;

    var lowest_x: u8 = 0xFF;
    var lowest_i: usize = self.fetch_ob_oam_data_count;
    var lowest_ob: *Object = undefined;
    const x1 = self.LX + 8;
    for (0..self.fetch_ob_oam_data_count) |i| {
        if (self.fetch_ob_oam_data_used[i]) continue;
        const ob = &self.OAM[self.fetch_ob_oam_data[i]];
        if (ob.X < lowest_x and x1 >= ob.X) {
            lowest_x = ob.X;
            lowest_i = i;
            lowest_ob = ob;
        }
    }
    if (lowest_i != self.fetch_ob_oam_data_count) {
        self.fetch_ob_oam_data_used[lowest_i] = true;
        self.fetch_ob_oam_current = lowest_ob;
        self.fetch_ob_oam_current_discard = @truncate(8 - (x1 - lowest_ob.X));
        return true;
    }
    return false;
}

fn tile_offset_ob(self: *PPU) u16 {
    const flip_y = self.fetch_ob_oam_current.Attr.FlipY;
    const h = @as(u16, 8) << self.LCDC.OSize;
    const ob_y1: u16 = (self.R[R_LY] + 16 - self.fetch_ob_oam_current.Y) % h;
    const ob_y = if (flip_y) h - ob_y1 - 1 else ob_y1;
    const tile: u16 = if (h == 8) self.fetch_ob_tile else self.fetch_ob_tile & 0xFE;
    return tile * 16 + ob_y * 2;
}

// FIXME: maybe batch the following into this function too? they seem to always
//  be reset alongside the bg fifo, but unsure if object fifo will change things
//  self.fetch_bg_shifted_tiles = 0;
//  self.fetch_shifter_x = 0;
//  self.fetch_state = .GetTile;
fn fetch_bg_reset(self: *PPU, mode: BFifoMode) void {
    //self.fetch_bg_data = 0;
    //self.fetch_bg_tile = 0;
    self.fetch_bg_fifo.reset();
    self.fetch_bg_fifo_mode = mode;
}

// TODO: move to math-related source file
pub fn interleave_u8(v1: u8, v2: u8) u16 {
    // https://graphics.stanford.edu/~seander/bithacks.html#InterleaveBMN
    var x: u32 = v1;
    var y: u32 = v2;
    inline for ([4]u32{ 0x00FF00FF, 0x0F0F0F0F, 0x33333333, 0x55555555 }, [4]u5{ 8, 4, 2, 1 }) |b, s| {
        x = (x | (x << s)) & b;
        y = (y | (y << s)) & b;
    }
    return @truncate(x | (y << 1));
}

fn tile_y_bg(self: *PPU) u16 {
    return self.tilemap_y_bg() % 8; // 8 scanlines (rows) per tile
}

fn tile_offset_bg(self: *PPU) u16 {
    const index: u16 = switch (self.LCDC.BWAddressingMode) { // LCDC.4
        0 => @bitCast(@as(i16, 0x100) + @as(i8, @bitCast(self.fetch_bg_tile))),
        1 => self.fetch_bg_tile, // NOTE: OBJ will always use this addressing
    };

    return index * 16 + self.tile_y_bg() * 2;
}

fn tilemap_y_bg(self: *const PPU) u8 {
    return switch (self.fetch_bg_fifo_mode) {
        .background => self.R[R_SCY] +% self.R[R_LY],
        .window => self.frame_window_y,
    };
}

fn tilemap_offset_bg(self: *PPU) u16 {
    const index = @as(u16, self.tilemap_y_bg()) / 8 * 32;

    const offset, const map2 = switch (self.fetch_bg_fifo_mode) {
        .background => .{ (self.R[R_SCX] / 8 + self.fetch_bg_shifted_tiles) % 32, self.LCDC.BTileMap },
        .window => .{ self.fetch_bg_shifted_tiles % 32, self.LCDC.WTileMap },
    };

    return 0x1800 + 0x400 * @as(u16, map2) + index + offset;
}

//------------------------------------------------------------------------------
// MEMORY BUS

const BusVtbl: BusIOVTable = .{
    .read = bus_read,
    .write = bus_write,
};

fn bus_read(b: *BusIO, addr: u16) u8 {
    assert((addr >= 0x8000 and addr < 0xA000) or
        (addr >= 0xFE00 and addr < 0xFEA0) or
        (addr >= 0xFF40 and addr < 0xFF4C));
    const self: *PPU = @alignCast(@fieldParentPtr("bus", b));
    return switch (addr) {
        0x8000...0x9FFF => if (self.ram_accessible()) self.RAM[addr - 0x8000] else 0xFF,
        0xFE00...0xFE9F => if (self.oam_accessible()) std.mem.sliceAsBytes(&self.OAM)[addr - 0xFE00] else 0xFF,
        0xFF40 => @bitCast(self.LCDC),
        0xFF41 => @bitCast(self.stat_get()),
        0xFF42 => self.R[R_SCY],
        0xFF43 => self.R[R_SCX],
        0xFF44 => self.R[R_LY],
        0xFF45 => self.R[R_LYC],
        0xFF46 => unreachable, // manage DMA directly on the memory bus
        0xFF47 => self.BGP,
        0xFF48, 0xFF49 => self.OBP[addr % 2],
        0xFF4A => self.R[R_WY],
        0xFF4B => self.R[R_WX],
        else => unreachable,
    };
}

fn bus_write(b: *BusIO, addr: u16, value: u8) void {
    assert((addr >= 0x8000 and addr < 0xA000) or
        (addr >= 0xFE00 and addr < 0xFEA0) or
        (addr >= 0xFF40 and addr < 0xFF4C));
    const self: *PPU = @alignCast(@fieldParentPtr("bus", b));
    switch (addr) {
        0x8000...0x9FFF => if (self.ram_accessible()) {
            self.RAM[addr - 0x8000] = value;
        },
        0xFE00...0xFE9F => if (self.oam_accessible()) {
            std.mem.sliceAsBytes(&self.OAM)[addr - 0xFE00] = value;
        },
        0xFF40 => self.LCDC = @bitCast(value),
        0xFF41 => self.stat_write(value),
        0xFF42 => self.R[R_SCY] = value,
        0xFF43 => self.R[R_SCX] = value,
        0xFF44 => {}, // LY is read-only
        0xFF45 => self.R[R_LYC] = value,
        0xFF46 => unreachable, // manage DMA directly on the memory bus
        0xFF47 => self.BGP = value,
        0xFF48, 0xFF49 => self.OBP[addr % 2] = value,
        0xFF4A => self.R[R_WY] = value,
        0xFF4B => self.R[R_WX] = value,
        else => unreachable,
    }
}

// FIXME: corrupts video memory, likely timing issue
inline fn ram_accessible(_: *PPU) bool {
    return true;
    //return self.mode != .PixelTransfer;
}

// FIXME: corrupts video memory, likely timing issue
inline fn oam_accessible(_: *PPU) bool {
    return true;
    //return self.mode != .PixelTransfer and self.mode != .OAMSearch;
}

//------------------------------------------------------------------------------

// TODO: remove? not actually ref'd by tests now, because CPU doesn't ref PPU
// TODO: make it functionally inert, not just a memory filler
pub var NullPPU: PPU = .init(&VTable.NullVtbl);

//------------------------------------------------------------------------------

test {
    std.testing.refAllDecls(PPU);
}
