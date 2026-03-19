//! pixel processing unit
//!
//! emulation of the PPU exclusive of the renderer/framebuffer. it does not render
//! pixels directly, but instead provides an interface for rendering functionality,
//! and can be used to drive external framebuffer/swapchain timing via callbacks.
const PPU = @This();

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;

const Addr = @import("gb_addr.zig");
const MMU = @import("gb_mmu.zig");
const Bus = @import("gb_bus.zig");
const BusIO = Bus.BusIO;

bus: BusIO,
mmu: *MMU,

/// packed array of 2-bit pixels
LCD: [SWAPCHAIN_SIZE]u8, // maintain back and front buffers for thread-safe copying
LCDi: u16, // current pixel (NOT bit or byte position) in swapchain; will always be in backbuffer part
RAM: [0x2000]u8,
R: [0x0C]u8,
LCDC: FlagLCDC,
STAT: FlagSTAT,
Enabled: bool,

// TODO: migrate registers to labels, maybe prefix them to keep them grouped in lsp
LX: u8,
BGP: Palette,
OBP: [2]Palette,

hclock: u16, // scanline t-cycles, aka 'dots'
mode: Mode,
int_stat: bool,

fetch_state: FetchState,
fetch_mode: FetchMode,
fetch_clock: u16,
fetch_ob_fifo: PixelFifo, // object/sprite
fetch_ob_fifo_oam_data_map: [16]u8,
fetch_ob_tile: u8,
fetch_ob_data: [2]u8,
fetch_ob_oam_data: [10]Object, // indices into OAM ([]Object)
fetch_ob_oam_data_count: u8,
fetch_ob_oam_data_index: u8,
fetch_ob_oam_search_index: u8,
fetch_ob_oam_current: *Object,
fetch_ob_oam_current_index: u8,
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

// reference information for users to track
info_count_render_frames: u64, // counted from pixels, not blank event
info_count_render_lines: u64, // counted from pixels, not blank event; not to be confused with scanlines
info_count_vblank: u64,
info_count_hblank: u64,
info_count_oam_search: u64,
info_count_pixel_transfer: u64,
info_count_put_pixel: u64,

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

pub const FRAME_PIXELS = 160 * 144;
pub const FRAME_SIZE = 0x1680;
pub const SWAPCHAIN_PIXELS = FRAME_PIXELS * 2;
pub const SWAPCHAIN_SIZE = FRAME_SIZE * 2;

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
        self.pixels = std.mem.zeroes([16]u2);
    }

    pub fn pop_one(self: *PixelFifo) u2 {
        assert(self.len > 0);
        defer self.head +%= 1;
        defer self.len -= 1;
        return self.pixels[self.head];
    }

    pub fn push_row(self: *PixelFifo, pixels: u16) void {
        assert(self.len <= 8);
        defer self.len += 8;

        for (0..8) |i| {
            const pi: u4 = @truncate(i + self.head + self.len);
            self.pixels[pi] = @truncate(pixels >> @as(u4, @truncate((7 - i) * 2)));
        }
    }

    pub fn merge_row(self: *PixelFifo, pixels: u16, discard: u3, ob_index: u8, ob_map: *[16]u8) void {
        assert(self.len <= 8);
        const num = @as(u8, 8) - discard;
        defer self.len = @max(self.len, num);

        for (0..num) |i| {
            const pi: u4 = @truncate(i + self.head);
            if (self.pixels[pi] == 0b00 or i >= self.len) {
                self.pixels[pi] = @truncate(pixels >> @as(u4, @truncate((7 - i - discard) * 2)));
                ob_map[pi] = ob_index;
            }
        }
    }
};

pub const Object = packed struct(u32) {
    Y: u8,
    X: u8,
    Tile: u8,
    Attr: ObjectAttributes,

    pub const ObjectAttributes = packed struct(u8) {
        CGBPalette: u3,
        CGBBank: u1,
        DMGPalette: u1,
        FlipX: bool,
        FlipY: bool,
        BWPriority: bool,
    };

    pub fn lessThan(_: void, lhs: Object, rhs: Object) bool {
        return lhs.X < rhs.X;
    }

    pub fn format(self: Object, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("OBJ ", .{});
        try writer.print("X:{d:0>3} Y:{d:0>3} T:{d:0>3}", .{ self.X, self.Y, self.Tile });
        try writer.print(" Attr:{d}{d}{d}{d}{d}{d}", .{ self.Attr.CGBPalette, self.Attr.CGBBank, self.Attr.DMGPalette, @intFromBool(self.Attr.FlipX), @intFromBool(self.Attr.FlipY), @intFromBool(self.Attr.BWPriority) });
    }
};

pub const Palette = packed struct(u8) {
    data: u8,

    pub const zero: Palette = @bitCast(@as(u8, 0));

    pub fn read(self: Palette, i: usize) u2 {
        assert(i < 4);
        return std.mem.readPackedIntNative(u2, @ptrCast(&self.data), i * 2);
    }

    pub fn format(self: Palette, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("{d}{d}{d}{d}", .{ self.read(0), self.read(1), self.read(2), self.read(3) });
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

//------------------------------------------------------------------------------

pub fn init(mmu: *MMU) PPU {
    return PPU{
        .bus = .{ .vtbl = &BusVtbl },
        .mmu = mmu,
        .R = std.mem.zeroes([0xC]u8),
        .LCD = std.mem.zeroes([SWAPCHAIN_SIZE]u8),
        .LCDi = 0,
        .RAM = std.mem.zeroes([0x2000]u8),
        .LCDC = .init,
        .STAT = .init,
        .Enabled = true,
        .LX = 0,
        .BGP = .zero,
        .OBP = .{ .zero, .zero },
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
        .fetch_ob_fifo_oam_data_map = std.mem.zeroes([16]u8),
        .fetch_ob_tile = 0,
        .fetch_ob_data = .{ 0, 0 },
        .fetch_ob_oam_data = std.mem.zeroes([10]Object),
        .fetch_ob_oam_data_count = 0,
        .fetch_ob_oam_data_index = 0,
        .fetch_ob_oam_search_index = 0,
        .fetch_ob_oam_current = undefined,
        .fetch_ob_oam_current_index = 0,
        .fetch_ob_oam_current_discard = 0,
        .frame_window_y = 0,
        .frame_window_y_seen = false,
        .info_count_vblank = 0,
        .info_count_hblank = 0,
        .info_count_oam_search = 0,
        .info_count_pixel_transfer = 0,
        .info_count_put_pixel = 0,
        .info_count_render_frames = 0,
        .info_count_render_lines = 0,
    };
}

/// copy frontbuffer (the currently presenting complete frame) to output buffer
pub fn copy_framebuffer(self: *const PPU, out: []u8) void {
    assert(out.len == FRAME_SIZE);
    const start = ((self.LCDi / FRAME_PIXELS) ^ 1) * FRAME_SIZE;
    @memcpy(out, self.LCD[start .. start + FRAME_SIZE]);
}

/// copy updated pixels in backbuffer to the top of output buffer, causing tearing
/// if necessary. to ensure whole output buffer is up-to-date, call in combination
/// with `copy_framebuffer`
pub fn copy_framebuffer_partial(self: *const PPU, out: []u8) void {
    assert(out.len == FRAME_SIZE);

    const i = self.LCDi; // thread safety

    const st = (i / FRAME_PIXELS) * FRAME_SIZE;
    const ed = i / 4;
    const ed_prev = (ed + FRAME_SIZE) % SWAPCHAIN_SIZE;
    const len = ed - st;

    const excess = i % 4;
    const mask = (@as(u8, 1) << @as(u3, @truncate(excess)) * 2) -% 1;
    const last = (self.LCD[ed] & mask) | (self.LCD[ed_prev] & ~mask);

    @memcpy(out[0..len], self.LCD[st..ed]);
    out[ed % FRAME_SIZE] = last;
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
        self.mmu.send_irq_stat();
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
            var obj: Object = undefined;
            for (0..4) |i| std.mem.asBytes(&obj)[i] =
                self.mmu.read(Addr.OAM + self.fetch_ob_oam_search_index * 4 + @as(u16, @truncate(i)));

            const y1 = self.R[R_LY] + 16;
            if (self.fetch_ob_oam_data_count < 10 and obj.X > 0 and
                y1 >= obj.Y and y1 < obj.Y + (@as(u8, 8) << self.LCDC.OSize))
            {
                defer self.fetch_ob_oam_data_count += 1;
                self.fetch_ob_oam_data[self.fetch_ob_oam_data_count] = obj;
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
    self.info_count_oam_search += 1; // NOTE(@goof): this is where the counter was implemented

    // WY=LY condition only checked each line at start of OAM search
    self.frame_window_y_seen |= self.R[R_LY] == self.R[R_WY];

    self.fetch_ob_oam_data_count = 0;
    self.fetch_ob_oam_data_index = 0;
    self.fetch_ob_oam_search_index = 0;
    //self.fetch_ob_oam_current = undefined;
    //self.fetch_ob_oam_current_index = 0;
    //self.fetch_ob_oam_current_discard = 0;

    return .OAMSearch;
}

fn line_transition_pixel_transfer(self: *PPU) Mode {
    assert(self.hclock == 80);
    self.info_count_pixel_transfer += 1;

    self.fetch_bg_reset(.background);
    self.fetch_bg_shifted_tiles = 0;
    self.fetch_ob_fifo.reset();
    self.fetch_ob_fifo_oam_data_map = std.mem.zeroes([16]u8);
    self.fetch_shifter_x = 0;
    _ = self.fetch_set_mode(.background); // fetch_mode, fetch_state, fetch_clock
    self.fetch_discard = self.R[R_SCX] % 8;
    self.LX = 0;
    std.mem.sort(Object, self.fetch_ob_oam_data[0..self.fetch_ob_oam_data_count], {}, Object.lessThan);
    return .PixelTransfer;
}

fn line_transition_hblank(self: *PPU) Mode {
    assert(self.hclock >= 252);
    assert(self.hclock < 370);
    self.info_count_hblank += 1;

    if (self.fetch_bg_fifo_mode == .window) self.frame_window_y += 1;
    return .HBlank;
}

fn line_transition_vblank(self: *PPU) Mode {
    self.info_count_vblank += 1;

    self.mmu.send_irq_vblank();
    return .VBlank;
}

//------------------------------------------------------------------------------
// PIXEL FIFO

// TODO: debug option to only show objects or background (i.e. force LCDC OEnable/BWEnable false)
fn fifo_push(self: *PPU) void {
    if (self.fetch_bg_fifo.len <= 8) return;
    if (self.fetch_mode == .object) return;

    if (self.fetch_discard > 0) {
        self.fetch_discard -= 1;
        _ = self.fetch_bg_fifo.pop_one();
        return;
    }

    const ob = &self.fetch_ob_oam_data[self.fetch_ob_fifo_oam_data_map[self.fetch_ob_fifo.head]];
    const pi_bg = self.fetch_bg_fifo.pop_one();
    const pi_ob = if (self.fetch_ob_fifo.len > 0) self.fetch_ob_fifo.pop_one() else 0;
    const ci_bg = if (self.LCDC.BWEnable) self.BGP.read(pi_bg) else 0;
    const ci_ob = self.OBP[ob.Attr.DMGPalette].read(pi_ob);

    const use_bg = (pi_ob == 0) or !self.LCDC.OEnable or
        (ob.Attr.BWPriority and self.LCDC.BWEnable and pi_bg > 0);

    const ci = if (use_bg) ci_bg else ci_ob;
    std.mem.writePackedIntNative(u2, &self.LCD, self.LCDi * 2, ci);
    self.LCDi = (self.LCDi + 1) % SWAPCHAIN_PIXELS;
    self.info_count_put_pixel += 1;
    self.info_count_render_frames += @intFromBool(self.info_count_put_pixel % FRAME_PIXELS == 0);
    self.info_count_render_lines += @intFromBool(self.info_count_put_pixel % 160 == 0);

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

    self.fetch_mode = mode: switch (self.fetch_mode) {
        .object => {
            if (self.fetch_clock % 2 == 0) break :mode .object; // 2 t-cycles per step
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
                    const flip_x = self.fetch_ob_oam_current.Attr.FlipX;
                    const a = if (flip_x) @bitReverse(self.fetch_ob_data[0]) else self.fetch_ob_data[0];
                    const b = if (flip_x) @bitReverse(self.fetch_ob_data[1]) else self.fetch_ob_data[1];
                    const pixels = interleave_u8(a, b);
                    self.fetch_ob_fifo.merge_row(
                        pixels,
                        self.fetch_ob_oam_current_discard,
                        self.fetch_ob_oam_current_index,
                        &self.fetch_ob_fifo_oam_data_map,
                    );

                    // prevent bg pump until all objects at this coordinate pushed
                    if (self.fetch_check_object_drawable()) break :st .GetTile;

                    break :mode self.fetch_set_mode(.background);
                },
            };
            break :mode .object;
        },
        .background => {
            if (self.fetch_check_object_drawable())
                continue :mode self.fetch_set_mode(.object);

            if (self.fetch_clock % 2 == 0) break :mode .background; // 2 t-cycles per step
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
                    self.fetch_bg_fifo.push_row(pixels);
                    self.fetch_bg_shifted_tiles += 1;

                    break :st .GetTile;
                },
            };
            break :mode .background;
        },
    };
}

/// do necessary book-keeping when changing between object/background fetch
fn fetch_set_mode(self: *PPU, mode: FetchMode) FetchMode {
    self.fetch_state = .GetTile;
    self.fetch_clock = 0;
    self.fetch_mode = mode;
    return mode;
}

// FIXME: confirm whether LCDC.OEnable should be checked here or fifo_push
/// checks for drawable objects at the current x-coordinate if the object buffer
/// and returns whether any were found, and updates
fn fetch_check_object_drawable(self: *PPU) bool {
    if (self.fetch_ob_oam_data_index >= self.fetch_ob_oam_data_count)
        return false;

    const ob = &self.fetch_ob_oam_data[self.fetch_ob_oam_data_index];
    const x1 = self.LX + 8;
    if (x1 >= ob.X) {
        defer self.fetch_ob_oam_data_index += 1;
        self.fetch_ob_oam_current = ob;
        self.fetch_ob_oam_current_index = self.fetch_ob_oam_data_index;
        self.fetch_ob_oam_current_discard = @truncate(x1 - ob.X);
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

const BusVtbl: BusIO.VTable = .{
    .read = bus_read,
    .write = bus_write,
};

fn bus_read(b: *BusIO, addr: u16) u8 {
    assert((addr >= Addr.VRAM and addr <= Addr.VRAM_END) or
        (addr >= Addr.LCDC and addr <= Addr.WX));
    assert(addr != Addr.DMA);
    const self: *PPU = @alignCast(@fieldParentPtr("bus", b));
    return switch (addr) {
        Addr.VRAM...Addr.VRAM_END => if (self.ram_accessible()) self.RAM[addr - Addr.VRAM] else 0xFF,
        Addr.LCDC => @bitCast(self.LCDC),
        Addr.STAT => @bitCast(self.stat_get()),
        Addr.SCY => self.R[R_SCY],
        Addr.SCX => self.R[R_SCX],
        Addr.LY => self.R[R_LY],
        Addr.LYC => self.R[R_LYC],
        Addr.DMA => unreachable, // manage DMA directly on the memory bus
        Addr.BGP => @bitCast(self.BGP),
        Addr.OBP0, Addr.OBP1 => @bitCast(self.OBP[addr % 2]),
        Addr.WY => self.R[R_WY],
        Addr.WX => self.R[R_WX],
        else => unreachable,
    };
}

fn bus_write(b: *BusIO, addr: u16, value: u8) void {
    assert((addr >= Addr.VRAM and addr <= Addr.VRAM_END) or
        (addr >= Addr.LCDC and addr <= Addr.WX));
    assert(addr != Addr.DMA);
    const self: *PPU = @alignCast(@fieldParentPtr("bus", b));
    switch (addr) {
        Addr.VRAM...Addr.VRAM_END => if (self.ram_accessible()) {
            self.RAM[addr - Addr.VRAM] = value;
        },
        Addr.LCDC => self.LCDC = @bitCast(value),
        Addr.STAT => self.stat_write(value),
        Addr.SCY => self.R[R_SCY] = value,
        Addr.SCX => self.R[R_SCX] = value,
        Addr.LY => {}, // LY is read-only
        Addr.LYC => self.R[R_LYC] = value,
        Addr.DMA => unreachable, // manage DMA directly on the memory bus
        Addr.BGP => self.BGP = @bitCast(value),
        Addr.OBP0, Addr.OBP1 => self.OBP[addr % 2] = @bitCast(value),
        Addr.WY => self.R[R_WY] = value,
        Addr.WX => self.R[R_WX] = value,
        else => unreachable,
    }
}

// FIXME: corrupts video memory, likely timing issue
inline fn ram_accessible(_: *PPU) bool {
    return true;
    //return self.mode != .PixelTransfer;
}

//------------------------------------------------------------------------------

test {
    std.testing.refAllDecls(PPU);
}
