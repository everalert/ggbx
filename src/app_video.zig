//! GB PPU interface implementation for the app
const Video = @This();

const std = @import("std");
const assert = std.debug.assert;
const panic = std.debug.panic;

const c = @import("c.zig").c;
const SDLE = @import("c.zig").SDLE;
const SDLEP = @import("c.zig").SDLEP;
const SDLTryErrorPrint = @import("c.zig").SDLTryErrorPrint;

const PPU = @import("gb_ppu.zig");

ppu: *PPU,

texture_screen: *c.SDL_Texture,
texture_vram_tiles: *c.SDL_Texture,
texture_vram_maps: *c.SDL_Texture,
framebuffer_screen: []u8,
framebuffer_vram_tiles: []u8,
framebuffer_vram_maps: []u8,
/// raw LCD data, to be copied immediately before rendering to avoid race conditions
copybuffer_screen: [0x1680]u8,
copybuffer_screen_dirty: bool,
rendered_frame: u64,
rendered_pixel: u64,

const PIXELFORMAT = c.SDL_PIXELFORMAT_RGBA8888;

pub const SIZE_MEMORY = SIZE_FRAMEBUFFER_SCREEN + SIZE_FRAMEBUFFER_VRAM_TILES + SIZE_FRAMEBUFFER_VRAM_MAPS;

const SIZE_FRAMEBUFFER_SCREEN = 160 * 144 * 4; // w * h * 4bpp
const SIZE_FRAMEBUFFER_VRAM_TILES = 16 * 8 * 64 * 3 * 4; // set_w * set_h * tile_pixels * tilesets * 4bpp
const SIZE_FRAMEBUFFER_VRAM_MAPS = 32 * 32 * 64 * 2 * 4; // map_w * map_h * tile_pixels * tilemaps * 4bpp

const OFF_FRAMEBUFFER_SCREEN = 0;
const OFF_FRAMEBUFFER_VRAM_TILES = END_FRAMEBUFFER_SCREEN;
const OFF_FRAMEBUFFER_VRAM_MAPS = END_FRAMEBUFFER_VRAM_TILES;

const END_FRAMEBUFFER_SCREEN = OFF_FRAMEBUFFER_SCREEN + SIZE_FRAMEBUFFER_SCREEN;
const END_FRAMEBUFFER_VRAM_TILES = OFF_FRAMEBUFFER_VRAM_TILES + SIZE_FRAMEBUFFER_VRAM_TILES;
const END_FRAMEBUFFER_VRAM_MAPS = OFF_FRAMEBUFFER_VRAM_MAPS + SIZE_FRAMEBUFFER_VRAM_MAPS;

/// caller must manage input resources and keep them alive while Video is in use
pub fn init(renderer: *c.SDL_Renderer, buffer: []u8, ppu: *PPU) Video {
    assert(buffer.len == SIZE_MEMORY);

    const screen = SDLEP(c.SDL_CreateTexture(renderer, PIXELFORMAT, c.SDL_TEXTUREACCESS_STREAMING, 160, 144));
    SDLEP(c.SDL_SetTextureScaleMode(screen, c.SDL_SCALEMODE_PIXELART));
    const tiles = SDLEP(c.SDL_CreateTexture(renderer, PIXELFORMAT, c.SDL_TEXTUREACCESS_STREAMING, 128, 64 * 3));
    SDLEP(c.SDL_SetTextureScaleMode(tiles, c.SDL_SCALEMODE_PIXELART));
    const maps = SDLEP(c.SDL_CreateTexture(renderer, PIXELFORMAT, c.SDL_TEXTUREACCESS_STREAMING, 256, 256 * 2));
    SDLEP(c.SDL_SetTextureScaleMode(maps, c.SDL_SCALEMODE_PIXELART));

    return Video{
        .ppu = ppu,
        .texture_screen = screen,
        .texture_vram_tiles = tiles,
        .texture_vram_maps = maps,
        .framebuffer_screen = buffer[OFF_FRAMEBUFFER_SCREEN..END_FRAMEBUFFER_SCREEN],
        .framebuffer_vram_tiles = buffer[OFF_FRAMEBUFFER_VRAM_TILES..END_FRAMEBUFFER_VRAM_TILES],
        .framebuffer_vram_maps = buffer[OFF_FRAMEBUFFER_VRAM_MAPS..END_FRAMEBUFFER_VRAM_MAPS],
        .copybuffer_screen = std.mem.zeroes([0x1680]u8),
        .copybuffer_screen_dirty = false,
        .rendered_frame = 0,
        .rendered_pixel = 0,
    };
}

// TODO: possibly remove this step and do all the update_screen work in here
//  directly; limiting the blocking time to a memcpy didn't seem to have the
//  expected effect on debug perf, so maybe the memcpy is just unnecessary work
// TODO: copy data for tiles and tilemaps; being lax about it for now since it
//  was never doing operations during CPU ticks to begin with
/// acquire data before doing rendering operations. access to PPU should be blocked
/// when calling this function (generally, indirectly via blocking CPU ticks)
pub fn copy_buffers(self: *Video, to_pixel: bool) void {
    if (self.ppu.info_count_render_frames > self.rendered_frame) {
        self.rendered_frame = self.ppu.info_count_render_frames;
        self.ppu.copy_framebuffer(&self.copybuffer_screen);
        self.copybuffer_screen_dirty = true;
    }

    if (to_pixel & (self.ppu.info_count_put_pixel > self.rendered_pixel)) {
        self.rendered_pixel = self.ppu.info_count_put_pixel;
        self.ppu.copy_framebuffer_partial(&self.copybuffer_screen);
        self.copybuffer_screen_dirty = true;
    }
}

pub fn draw_screen(self: *Video, r: *c.SDL_Renderer, x: f32, y: f32, s: f32) void {
    self.update_screen();
    draw(r, self.texture_screen, x, y, s);
}

pub fn draw_tiles(self: *const Video, r: *c.SDL_Renderer, x: f32, y: f32, s: f32) void {
    self.update_tiles();
    draw(r, self.texture_vram_tiles, x, y, s);
}

// TODO: opt to draw screen position overlay
// TODO: opt to draw window position overlay
pub fn draw_tilemaps(self: *const Video, r: *c.SDL_Renderer, x: f32, y: f32, s: f32) void {
    self.update_tilemaps();
    draw(r, self.texture_vram_maps, x, y, s);
}

pub fn update_screen(self: *Video) void {
    if (!self.copybuffer_screen_dirty) return;
    self.copybuffer_screen_dirty = false;

    for (0..160 * 144) |pi| {
        const ci = std.mem.readPackedIntNative(u2, &self.copybuffer_screen, pi * 2);
        std.mem.bytesAsSlice(u32, self.framebuffer_screen)[pi] =
            (@as(u32, PPU.COLOR_MAP[ci]) << 8) | 0x000000FF;
    }

    framebuffer_to_texture(self.framebuffer_screen, self.texture_screen);
}

// FIXME: assumes default ppu mode/settings; account for ppu tilemap config
pub fn update_tiles(self: *const Video) void {
    for (0..16 * 8 * 3) |tile_i| {
        const vram_offset = tile_i * 16;
        const buf_row = tile_i / 16;
        const buf_row_tile = tile_i % 16;

        const bi_base = buf_row * 1024 + buf_row_tile * 8; // row * row_stride(16*64) + row_x_start
        for (0..8) |tile_y| {
            const ram_i = vram_offset + tile_y * 2;
            const tile_row_pixels = PPU.interleave_u8(self.ppu.RAM[ram_i + 0], self.ppu.RAM[ram_i + 1]);

            const y_stride_total = 128 * tile_y; // pixels(8) * row_tiles(16) * y
            inline for (0..8) |i| {
                const bi = bi_base + y_stride_total + i;
                const px: u2 = @truncate(tile_row_pixels >> @as(u4, @truncate((7 - i) * 2)));
                const ci = self.ppu.BGP.read(px);
                std.mem.bytesAsSlice(u32, self.framebuffer_vram_tiles)[bi] =
                    (@as(u32, PPU.COLOR_MAP[ci]) << 8) | 0x000000FF;
            }
        }
    }

    framebuffer_to_texture(self.framebuffer_vram_tiles, self.texture_vram_tiles);
}

// FIXME: rework such that tile resolution takes into account addressing mode
// FIXME: assumes default ppu mode/settings; account for ppu tilemap config
pub fn update_tilemaps(self: *const Video) void {
    for (0..32 * 32 * 2) |tile_i| {
        const tile: usize = self.ppu.RAM[0x1800 + tile_i];
        const tilebuf_offset = ((tile / 16) * 1024 + (tile % 16) * 8) * 4; // (row*row_stride+row_x_start)*4bpp
        const tilebuf_stride = 16 * 8 * 4;
        const mapbuf_offset = ((tile_i / 32) * 2048 + (tile_i % 32) * 8) * 4;
        const mapbuf_stride = 32 * 8 * 4;
        for (0..8) |tile_y| {
            const dst_i: usize = mapbuf_offset + mapbuf_stride * tile_y;
            const src_i: usize = tilebuf_offset + tilebuf_stride * tile_y;
            const dst = self.framebuffer_vram_maps[dst_i .. dst_i + 32];
            const src = self.framebuffer_vram_tiles[src_i .. src_i + 32];
            @memcpy(dst, src);
        }
    }

    framebuffer_to_texture(self.framebuffer_vram_maps, self.texture_vram_maps);
}

fn draw(r: *c.SDL_Renderer, t: *c.SDL_Texture, x: f32, y: f32, s: f32) void {
    SDLEP(c.SDL_SetRenderDrawColor(r, 0xFF, 0xFF, 0xFF, 0xFF));
    SDLEP(c.SDL_RenderTexture(r, t, null, &.{
        .x = x,
        .y = y,
        .w = @as(f32, @floatFromInt(t.w)) * s,
        .h = @as(f32, @floatFromInt(t.h)) * s,
    }));
}

fn framebuffer_to_texture(fb: []u8, t: *c.SDL_Texture) void {
    var pixels: [*]u32 = undefined;
    var pitch: c_int = undefined; // in bytes, not values
    if (c.SDL_LockTexture(t, null, @ptrCast(&pixels), &pitch)) {
        defer c.SDL_UnlockTexture(t);
        const buf = std.mem.bytesAsSlice(u32, fb);
        for (0..@as(u32, @bitCast(t.w * t.h))) |i| pixels[i] = buf[i];
    }
}
