const std = @import("std");
const assert = std.debug.assert;
const panic = std.debug.panic;

const c = @import("c.zig").c;
const SDLE = @import("c.zig").SDLE;
const SDLEP = @import("c.zig").SDLEP;
const SDLTryErrorPrint = @import("c.zig").SDLTryErrorPrint;

const Processor = @import("gb_processor.zig");
const Memory = @import("gb_memory.zig");
const PPU = @import("gb_ppu.zig");

const BOOT = @embedFile("boot-dmg");
const GAME = @embedFile("game-tetris");
var ROM = @as([0x8000]u8, @splat(0xFF)); // "empty" ROM (no cart) returns 1 bits on real hardware
var WRAM = std.mem.zeroes([0x2000]u8);
var VRAM = std.mem.zeroes([0x2000]u8);
var OAM = std.mem.zeroes([0xA0]u8);
var FRAMEBUFFER = std.mem.zeroes([160 * 144 * 4]u8);

const WINDOW_W = 160 * 6;
const WINDOW_H = 144 * 6;
const PIXELFORMAT = c.SDL_PIXELFORMAT_RGBA8888;

const Renderer = struct {
    window: ?*c.SDL_Window,
    renderer: ?*c.SDL_Renderer,

    gb_ppu: PPU,
    gb_screen: *c.SDL_Texture,
    gb_framebuffer: []u8,

    pub const empty: Renderer = .{
        .window = null,
        .renderer = null,
        .gb_ppu = undefined,
        .gb_screen = undefined,
        .gb_framebuffer = undefined,
    };

    pub fn init(gb_fb: []u8, gb_vram: []u8, gb_oam: []u8) !Renderer {
        assert(gb_fb.len == 160 * 144 * 4); // w * h * rgba

        var rd: Renderer = .empty;

        SDLE(c.SDL_SetHint(c.SDL_HINT_RENDER_VSYNC, "1")) catch {};
        try SDLE(c.SDL_CreateWindowAndRenderer("GGBX", WINDOW_W, WINDOW_H, 0, &rd.window, &rd.renderer));

        errdefer comptime unreachable;
        SDLEP(c.SDL_SetRenderDrawBlendMode(rd.renderer, c.SDL_BLENDMODE_BLEND));
        //SDLE(c.SDL_SetWindowResizable(rd.window, true)) catch {};

        rd.gb_ppu = .init(gb_vram, gb_oam, &PPUVTable);
        rd.gb_framebuffer = gb_fb;
        rd.gb_screen =
            SDLEP(c.SDL_CreateTexture(rd.renderer, PIXELFORMAT, c.SDL_TEXTUREACCESS_STREAMING, 160, 144));
        SDLEP(c.SDL_SetTextureScaleMode(rd.gb_screen, c.SDL_SCALEMODE_PIXELART));

        return rd;
    }

    pub fn deinit(self: *Renderer) void {
        c.SDL_DestroyWindow(self.window);
        c.SDL_DestroyRenderer(self.renderer);
    }

    pub const PPUVTable = PPU.VTable{
        .put_pixel = ppu_put_pixel,
        .cb_vblank = ppu_cb_vblank,
        .cb_hblank = PPU.VTable.null_cb,
        .cb_oam_search = PPU.VTable.null_cb,
        .cb_pixel_transfer = PPU.VTable.null_cb,
    };

    fn ppu_put_pixel(ppu: *PPU, x: u8, y: u8, rgb: u24) void {
        const self: *Renderer = @alignCast(@fieldParentPtr("gb_ppu", ppu));
        const i = (@as(u16, y) * 160 + x);
        std.mem.bytesAsSlice(u32, self.gb_framebuffer)[i] = (@as(u32, rgb) << 8) | 0x000000FF;
    }

    fn ppu_cb_vblank(ppu: *PPU) void {
        const self: *Renderer = @alignCast(@fieldParentPtr("gb_ppu", ppu));
        var pixels: [*]u32 = undefined;
        var pitch: c_int = undefined; // in bytes, not values
        if (c.SDL_LockTexture(self.gb_screen, null, @ptrCast(&pixels), &pitch)) {
            defer c.SDL_UnlockTexture(self.gb_screen);
            const fb = std.mem.bytesAsSlice(u32, self.gb_framebuffer);
            for (0..160 * 144) |i| pixels[i] = fb[i];
        }
    }
};

const App = struct {
    gpa: std.heap.DebugAllocator(.{}),
    alloc: std.mem.Allocator,

    rd: Renderer,

    gb_memory: Memory.StandardMemory,
    gb_cpu: Processor,

    step: bool,

    pub fn init(self: *App) void {
        c.SDL_SetMainReady();
        SDLEP(c.SDL_SetAppMetadata("GGBX", "0.0.0", "com.galeforce.ggbx"));
        SDLEP(c.SDL_Init(c.SDL_INIT_VIDEO));

        self.gpa = .{};
        self.alloc = self.gpa.allocator();

        // SDL VIDEO INIT

        self.rd = Renderer.init(&FRAMEBUFFER, &VRAM, &OAM) catch |e|
            std.debug.panic("initializing RenderData failed: {s}", .{@errorName(e)});

        // APP

        @memcpy(&ROM, GAME);
        self.gb_memory = .init(&ROM, &WRAM, &self.rd.gb_ppu, BOOT);
        self.gb_cpu = .init(&self.gb_memory.memory, &self.rd.gb_ppu);

        self.step = true;
    }

    pub fn deinit(self: *App) void {
        self.rd.deinit(); // FIXME: don't like this alloc so much
    }
};

var APP: App = undefined;

pub export fn SDL_AppInit(app: **App, argc: c_int, argv: [*][:0]u8) c.SDL_AppResult {
    _ = argc;
    _ = argv;

    APP.init();
    app.* = &APP;
    return c.SDL_APP_CONTINUE;
}

pub export fn SDL_AppQuit(app: *App, _: c.SDL_AppResult) void {
    app.deinit();
}

// normally WM_PAINT would be handled here to smoothly re-render during resize,
// but SDL3 has no mechanism for accessing it in a 'normal' app, so we use a
// callback app, which handles that case for us
pub export fn SDL_AppEvent(app: *App, event: *c.SDL_Event) c.SDL_AppResult {
    switch (event.type) {
        c.SDL_EVENT_QUIT => {
            return c.SDL_APP_SUCCESS;
        },
        c.SDL_EVENT_KEY_DOWN => {
            if (event.key.scancode == c.SDL_SCANCODE_RETURN)
                app.step = true;
        },
        else => {},
    }
    return c.SDL_APP_CONTINUE;
}

pub export fn SDL_AppIterate(app: *App) c.SDL_AppResult {
    const rd = &app.rd;

    // NOTE: frame advance helper for debugging
    //if (!app.step) return c.SDL_APP_CONTINUE;
    //app.step = false;

    var time: i64 = undefined;
    SDLEP(c.SDL_GetCurrentTime(&time));

    // 70224 t-cycles per screen refresh
    // 4194304 t-cycles per second
    // = 59.7275005696 FPS
    for (0..70224) |_| try app.gb_cpu.tick();

    SDLEP(c.SDL_SetRenderDrawColor(rd.renderer, 0x00, 0x00, 0x22, 0xFF));
    SDLEP(c.SDL_RenderClear(rd.renderer));
    SDLEP(c.SDL_SetRenderDrawColor(rd.renderer, 0xFF, 0xFF, 0xFF, 0xFF));
    SDLEP(c.SDL_RenderTexture(app.rd.renderer, app.rd.gb_screen, null, null));
    SDLEP(c.SDL_RenderPresent(rd.renderer));

    return c.SDL_APP_CONTINUE;
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const alloc = gpa.allocator();

    const args = try std.process.argsAlloc(alloc);
    defer std.process.argsFree(alloc, args);

    _ = c.SDL_main(@intCast(args.len), @ptrCast(args.ptr));
}

test {
    _ = @import("gb_instruction.zig");
    _ = @import("gb_processor.zig");
    _ = @import("gb_memory.zig");
    _ = @import("gb_ppu.zig");

    _ = @import("gb_test_singlestep.zig");
}
