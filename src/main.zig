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
const Audio = @import("app_audio.zig");
const Input = @import("app_input.zig");

const BOOT = @embedFile("boot-dmg");
// test roms
//const GAME = @embedFile("game-dmg-acid2");
//const GAME = @embedFile("game-blargg-cpu-instrs");
//const GAME = @embedFile("game-blargg-cpu-instrs-01");
//const GAME = @embedFile("game-mooneye-mbc1-bits-ramg");
//const GAME = @embedFile("game-bully");
// games
//const GAME = @embedFile("game-tetris");
//const GAME = @embedFile("game-tennis");
//const GAME = @embedFile("game-mario");
//const GAME = @embedFile("game-drmario");
const GAME = @embedFile("game-zelda");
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

        SDLE(c.SDL_SetHint(c.SDL_HINT_RENDER_VSYNC, "1")) catch {};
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

pub const App = struct {
    gpa: std.heap.DebugAllocator(.{}),
    alloc: std.mem.Allocator,

    rd: Renderer,
    input: Input,
    audio: Audio,

    time: i64,
    time_dt: i64,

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
        SDLEP(c.SDL_Init(c.SDL_INIT_VIDEO | c.SDL_INIT_AUDIO | c.SDL_INIT_GAMEPAD));

        self.gpa = .{};
        self.alloc = self.gpa.allocator();

        // APP

        self.time = 0;

        self.gb_cart = .init_auto(GAME, &ERAM);
        self.gb_cpu = .init(&self.gb_memory.memory);
        self.gb_apu = .init(&APU.VTable.NullVTable, &self.gb_memory.memory);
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

        // SDL VIDEO INIT

        self.rd = Renderer.init(&MEM_VIDEO, &self.gb_memory.memory) catch |e|
            panic("initializing RenderData failed: {t}", .{e});
        self.audio = .init(self, &self.gb_memory.memory);
        self.input = .init(&self.gb_memory.memory);

        // TODO: option to skip boot rom by setting initial values instead of fast forward
        // FIXME: remove, for testing
        // FIXME: enabling this crashes the emulator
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

    // TODO: large array size, and dynamically pushing based on loop length, since
    //  the number of samples until the next gb audio frame is not fixed due to
    //  DIV timer stuff
    // (32KiHz / gb_audio_frames_per_second(512)) * bits_per_channel(8) * channels(2)
    // 128 t-cycles per sample
    // 64 samples per audio frame per channel
    const SilentAudioFrame: [128]u8 = blk: {
        var samples: [128]u8 = undefined;
        @memset(&samples, 0x80); // 128 is silent value for u8 audio sample
        break :blk samples;
    };

    // TODO: worth sanity checking against total_amount?
    // NOTE: audio used for timing of overall emulation, so (for now?) all the
    //  tick pacing stuff lives here
    // NOTE: this callback assumes there will be no competing SDL API usage
    //  that may cause a segfault (such as renderer ops); any actions that may
    //  do so should lock the audio stream to prevent this callback running
    // FIXME: confirm game boy audio frames are always the same length regardless
    //  of manual DIV writing action, if sizing them against DIV
    // FIXME: re-impl app.debug_uncap_framerate; non-functional since moving to
    //  audio-synced timing
    pub fn cb_audio_stream(
        data: ?*anyopaque,
        stream: ?*c.SDL_AudioStream,
        addtl_amount: c_int,
        _: c_int, // total_amount
    ) callconv(.c) void {
        const self: *App = @ptrCast(@alignCast(data.?));

        var ignoring_vblank = false;
        var ignoring_apu_tick = false;
        var pushed: c_int = 0;

        const should_start = (!self.debug_step_enabled or self.debug_step_once);
        const should_stop_at_vblank = (self.debug_step_enabled and self.debug_step_once);

        // TODO: move the audio output/accumulation-related stuff to app_audio,
        //  so that all this has to do is call something like "emit_audio_buffer"
        ignoring_vblank = self.rd.gb_video.ppu.mode == .VBlank;
        while (pushed < addtl_amount) : (pushed += SilentAudioFrame.len) {
            const should_continue =
                !should_stop_at_vblank or ignoring_vblank or self.rd.gb_video.ppu.mode != .VBlank;

            if (should_start and should_continue) {
                defer {
                    ignoring_vblank &= self.rd.gb_video.ppu.mode == .VBlank;
                    if (!ignoring_vblank and self.rd.gb_video.ppu.mode == .VBlank)
                        self.debug_step_once = false;
                }

                var frame = std.mem.zeroes(@TypeOf(SilentAudioFrame));
                var frame_i: usize = 0;
                var sampleL: u32 = 0;
                var sampleR: u32 = 0;
                ignoring_apu_tick = self.gb_apu.IsFirstAudioFrameTick;
                while (ignoring_apu_tick or !self.gb_apu.IsFirstAudioFrameTick) {
                    defer ignoring_apu_tick &= self.gb_apu.IsFirstAudioFrameTick;
                    self.gb_cpu.tick() catch |e| panic("cb_audio_stream cpu.tick error: {t}", .{e});
                    const samples = self.gb_apu.sample(); // TODO: FIR filter?
                    sampleL +|= samples.L;
                    sampleR +|= samples.R;
                    if (self.gb_cpu.ClockCycle % 128 == 0) { // 128 t-cycles per sample
                        frame[frame_i + 0] = @truncate(sampleL / 128);
                        frame[frame_i + 1] = @truncate(sampleR / 128);
                        frame_i += 2;
                        sampleL = 0;
                        sampleR = 0;
                    }
                }

                // TODO: push real audio samples to stream; this is only here to trick
                //  SDL into progressing the timing
                SDLEP(c.SDL_PutAudioStreamData(stream, &frame, frame.len));
            } else {
                // not ticking cpu, so not outputting sound
                SDLEP(c.SDL_PutAudioStreamData(stream, &SilentAudioFrame, SilentAudioFrame.len));
            }
        }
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
    app.time_dt = time - app.time;
    app.time = time;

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

    SDLEP(c.SDL_SetRenderDrawColor(rd.renderer, 0x00, 0x00, 0x22, 0xFF));
    SDLEP(c.SDL_RenderClear(rd.renderer));
    defer SDLEP(c.SDL_RenderPresent(rd.renderer));

    // TODO: blocking here at all causes huge lag in debug builds that stops the
    //  rendering for up to seconds at a time, even for trivially short tasks such
    //  as a ~5KiB memcpy. for this reason the emu core api is changed to a
    //  lockless and callback-less approach, but in theory blocking could be used
    //  to guarantee rendering at exactly vblank or such, so doing this in a way
    //  that doesn't stall still needs to be investigated
    //SDLEP(c.SDL_LockAudioStream(app.audio.stream));
    //defer SDLEP(c.SDL_UnlockAudioStream(app.audio.stream));
    app.rd.gb_video.copy_buffers();

    rd.gb_video.draw_screen(rd.renderer, 0, 0, SCREEN_SCALE);
    if (app.debug_show_vram) {
        rd.gb_video.draw_tiles(rd.renderer, 0, 0, 1);
        rd.gb_video.draw_tilemaps(rd.renderer, 0, 192, 1);
    }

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
