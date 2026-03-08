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
const APU = @import("gb_apu.zig");
const Timer = @import("gb_timer.zig");
const Cart = @import("gb_cart.zig");
const Joypad = @import("gb_joypad.zig");

const Video = @import("app_video.zig");
const Input = @import("app_input.zig");

const BOOT = @embedFile("boot-dmg");
// test roms
//const GAME = @embedFile("game-dmg-acid2");
//const GAME = @embedFile("game-blargg-cpu-instrs");
//const GAME = @embedFile("game-blargg-cpu-instrs-01");
//const GAME = @embedFile("game-bully");
// games
const GAME = @embedFile("game-tetris");
//const GAME = @embedFile("game-tennis");
//const GAME = @embedFile("game-mario");
//const GAME = @embedFile("game-drmario");
//const GAME = @embedFile("game-zelda");
//const GAME = @embedFile("game-pokemon-yellow"); // type 1B: MBC5+RAM+BATTERY
//const GAME = @embedFile("game-pokemon-silver"); // type 10: MBC3+RAM+BATTERY+RTC
//const GAME = @embedFile("game-warioland2"); // type 13: MBC3+RAM+BATTERY
//const GAME = @embedFile("game-kirbypinball"); // type 06: MBC2+BATTERY
//const GAME = @embedFile("game-dragonball"); // type 06: MBC2+BATTERY

var ERAM = std.mem.zeroes([0x20000]u8); // max ram size regardless of cart/mapper (128KiB)
var WRAM = std.mem.zeroes([0x2000]u8);
var MEM_VIDEO = std.mem.zeroes([Video.SIZE_MEMORY]u8);

const SCREEN_SCALE = 5;
const WINDOW_W = 160 * SCREEN_SCALE;
const WINDOW_H = 144 * SCREEN_SCALE;
const PIXELFORMAT = c.SDL_PIXELFORMAT_RGBA8888;

const Renderer = struct {
    window: *c.SDL_Window,
    renderer: *c.SDL_Renderer,

    gb_video: Video,

    pub fn init(video_memory: []u8, memory: *Memory) !Renderer {
        var window: ?*c.SDL_Window = undefined;
        var renderer: ?*c.SDL_Renderer = undefined;

        SDLE(c.SDL_SetHint(c.SDL_HINT_RENDER_VSYNC, "0")) catch {};
        try SDLE(c.SDL_CreateWindowAndRenderer("GGBX", WINDOW_W, WINDOW_H, 0, &window, &renderer));
        errdefer comptime unreachable;

        SDLEP(c.SDL_SetRenderDrawBlendMode(renderer, c.SDL_BLENDMODE_BLEND));
        //SDLE(c.SDL_SetWindowResizable(rd.window, true)) catch {};

        return Renderer{
            .window = window.?,
            .renderer = renderer.?,
            .gb_video = .init(renderer.?, video_memory, memory),
        };
    }

    pub fn deinit(self: *Renderer) void {
        c.SDL_DestroyWindow(self.window);
        c.SDL_DestroyRenderer(self.renderer);
    }
};

const App = struct {
    gpa: std.heap.DebugAllocator(.{}),
    alloc: std.mem.Allocator,

    rd: Renderer,
    input: Input,

    time: i64,
    time_accumulator: i64,

    gb_memory: Memory.StandardMemory,
    gb_cpu: Processor,
    gb_apu: APU,
    gb_timer: Timer,
    gb_cart: Cart, // TODO: relocate

    debug_step_enabled: bool,
    debug_step_once: bool,
    debug_uncap_framerate: bool,
    debug_show_vram: bool,
    debug_print: bool,

    pub fn init(self: *App) void {
        c.SDL_SetMainReady();
        SDLEP(c.SDL_SetAppMetadata("GGBX", "0.0.0", "com.galeforce.ggbx"));
        SDLEP(c.SDL_Init(c.SDL_INIT_VIDEO | c.SDL_INIT_GAMEPAD));

        self.gpa = .{};
        self.alloc = self.gpa.allocator();

        // SDL VIDEO INIT

        self.rd = Renderer.init(&MEM_VIDEO, &self.gb_memory.memory) catch |e|
            panic("initializing RenderData failed: {t}", .{e});
        self.input = .init(&self.gb_memory.memory);

        // APP

        self.time = 0;
        self.time_accumulator = 0;

        self.gb_cart = .init_auto(GAME, &ERAM);
        self.gb_cpu = .init(&self.gb_memory.memory);
        self.gb_apu = .init(&APU.NullVTable, &self.gb_memory.memory);
        self.gb_timer = .init(&self.gb_memory.memory);
        self.gb_memory = .init(
            &self.gb_cpu,
            &self.rd.gb_video.ppu,
            &self.gb_apu,
            &self.gb_timer,
            &self.input.joypad,
            &self.gb_cart,
            &WRAM,
            BOOT,
        );

        // TODO: option to skip boot rom by setting initial values instead of fast forward
        // FIXME: remove, for testing
        // skip boot sequence for now
        //while (self.gb_cpu.PC != 0x100) try self.gb_cpu.tick();

        self.debug_step_enabled = false;
        self.debug_step_once = false;
        self.debug_uncap_framerate = false;
        self.debug_show_vram = false;
        self.debug_print = false;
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
        c.SDL_EVENT_KEY_DOWN, c.SDL_EVENT_KEY_UP => {
            app.input.handle_event(event);

            switch (event.key.scancode) {
                c.SDL_SCANCODE_SPACE => if (event.key.down) {
                    app.debug_step_enabled = true;
                    app.debug_step_once = true;
                },
                c.SDL_SCANCODE_RETURN => if (event.key.down) {
                    app.debug_step_enabled = !app.debug_step_enabled;
                },
                c.SDL_SCANCODE_LSHIFT => if (event.key.down) {
                    app.debug_show_vram = !app.debug_show_vram;
                },
                c.SDL_SCANCODE_P => app.debug_print = event.key.down,
                c.SDL_SCANCODE_F => app.debug_uncap_framerate = event.key.down,
                else => {},
            }
        },
        c.SDL_EVENT_GAMEPAD_ADDED => app.input.handle_event(event),
        c.SDL_EVENT_GAMEPAD_REMOVED => app.input.handle_event(event),
        c.SDL_EVENT_GAMEPAD_AXIS_MOTION => app.input.handle_event(event),
        c.SDL_EVENT_GAMEPAD_BUTTON_DOWN, c.SDL_EVENT_GAMEPAD_BUTTON_UP => app.input.handle_event(event),
        else => {},
    }
    return c.SDL_APP_CONTINUE;
}

pub export fn SDL_AppIterate(app: *App) c.SDL_AppResult {
    const rd = &app.rd;

    var time: i64 = undefined;
    SDLEP(c.SDL_GetCurrentTime(&time));
    const dt = time - app.time;
    app.time = time;
    app.time_accumulator += dt;

    // rough NS per GB frame
    const do_new_gb_frame = app.debug_uncap_framerate or app.time_accumulator >= 16742706;

    // prevent lag spikes from getting the accumulator out of control
    defer app.time_accumulator = @min(app.time_accumulator, 16742706 * 3);

    SDLEP(c.SDL_SetRenderDrawColor(rd.renderer, 0x00, 0x00, 0x22, 0xFF));
    SDLEP(c.SDL_RenderClear(rd.renderer));

    // 70224 t-cycles per screen refresh
    // 4194304 t-cycles per second
    // = 59.7275005696 FPS
    // = 0.0167427063 seconds per frame
    // = 16742706.2988281 nanoseconds per frame
    // PC=0x100 reached at tick 23385028 with boot-dmg
    if (do_new_gb_frame and (!app.debug_step_enabled or app.debug_step_once)) {
        for (0..70224) |_| try app.gb_cpu.tick();
        app.time_accumulator -|= 16742706;
    }
    app.debug_step_once = false;

    if (app.debug_print) {
        std.log.debug("debug_print", .{});
        std.debug.print("  cycle {d}\n", .{app.gb_cpu.ClockCycle});
        std.debug.print("  OBP: {f} {f}\n", .{ app.rd.gb_video.ppu.OBP[0], app.rd.gb_video.ppu.OBP[0] });
        std.debug.print("  oam_data\n", .{});
        for (0..5) |i| {
            std.debug.print("  [{d:0>2}] {f}", .{ i, &app.rd.gb_video.ppu.fetch_ob_oam_data[i] });
            std.debug.print("    [{d:0>2}] {f}", .{ i + 5, &app.rd.gb_video.ppu.fetch_ob_oam_data[i + 5] });
            std.debug.print("\n", .{});
        }
        std.debug.print("  OAM\n", .{});
        for (0..20) |i| {
            const oam_j = @as(*align(1) PPU.Object, @ptrCast(@alignCast(&app.gb_memory.OAM[i * 4])));
            const oam_k = @as(*align(1) PPU.Object, @ptrCast(@alignCast(&app.gb_memory.OAM[(i + 20) * 4])));
            std.debug.print("  [{d:0>2}] {f}", .{ i, oam_j });
            std.debug.print("    [{d:0>2}] {f}", .{ i + 20, oam_k });
            std.debug.print("\n", .{});
        }
    }
    app.debug_print = false;

    rd.gb_video.draw_screen(rd.renderer, 0, 0, SCREEN_SCALE);
    if (app.debug_show_vram) {
        rd.gb_video.draw_tiles(rd.renderer, 0, 0, 1);
        rd.gb_video.draw_tilemaps(rd.renderer, 0, 192, 1);
    }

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
    std.testing.refAllDecls(@This());
    _ = @import("gb.zig");
    _ = @import("gb_test_singlestep.zig");
}
