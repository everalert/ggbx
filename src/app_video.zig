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

ppu: PPU,
texture_screen: *c.SDL_Texture,
framebuffer_screen: []u8,

const PIXELFORMAT = c.SDL_PIXELFORMAT_RGBA8888;

pub const SIZE_MEMORY = SIZE_FRAMEBUFFER_SCREEN + SIZE_VRAM + SIZE_OAM;

const SIZE_VRAM = 0x2000;
const SIZE_OAM = 0xA0;
const SIZE_FRAMEBUFFER_SCREEN = 160 * 144 * 4; // w * h * rgba

const OFF_VRAM = 0;
const OFF_OAM = END_VRAM;
const OFF_FRAMEBUFFER_SCREEN = END_OAM;

const END_VRAM = OFF_VRAM + SIZE_VRAM;
const END_OAM = OFF_OAM + SIZE_OAM;
const END_FRAMEBUFFER_SCREEN = OFF_FRAMEBUFFER_SCREEN + SIZE_FRAMEBUFFER_SCREEN;

/// caller must manage input resources and keep them alive while Video is in use
pub fn init(renderer: *c.SDL_Renderer, memory: []u8) Video {
    assert(memory.len == SIZE_MEMORY);

    const screen = SDLEP(c.SDL_CreateTexture(renderer, PIXELFORMAT, c.SDL_TEXTUREACCESS_STREAMING, 160, 144));
    SDLEP(c.SDL_SetTextureScaleMode(screen, c.SDL_SCALEMODE_PIXELART));

    return Video{
        .ppu = .init(memory[OFF_VRAM..END_VRAM], memory[OFF_OAM..END_OAM], &PPUVTable),
        .texture_screen = screen,
        .framebuffer_screen = memory[OFF_FRAMEBUFFER_SCREEN..END_FRAMEBUFFER_SCREEN],
    };
}

//------------------------------------------------------------------------------
// INTERFACE

const PPUVTable = PPU.VTable{
    .put_pixel = ppu_put_pixel,
    .cb_vblank = ppu_cb_vblank,
    .cb_hblank = PPU.VTable.null_cb,
    .cb_oam_search = PPU.VTable.null_cb,
    .cb_pixel_transfer = PPU.VTable.null_cb,
};

fn ppu_put_pixel(ppu: *PPU, x: u8, y: u8, rgb: u24) void {
    const self: *Video = @alignCast(@fieldParentPtr("ppu", ppu));
    const i = (@as(u16, y) * 160 + x);
    std.mem.bytesAsSlice(u32, self.framebuffer_screen)[i] = (@as(u32, rgb) << 8) | 0x000000FF;
}

fn ppu_cb_vblank(ppu: *PPU) void {
    const self: *Video = @alignCast(@fieldParentPtr("ppu", ppu));
    var pixels: [*]u32 = undefined;
    var pitch: c_int = undefined; // in bytes, not values
    if (c.SDL_LockTexture(self.texture_screen, null, @ptrCast(&pixels), &pitch)) {
        defer c.SDL_UnlockTexture(self.texture_screen);
        const fb = std.mem.bytesAsSlice(u32, self.framebuffer_screen);
        for (0..160 * 144) |i| pixels[i] = fb[i];
    }
}
