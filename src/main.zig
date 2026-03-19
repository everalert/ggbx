const std = @import("std");
const assert = std.debug.assert;
const panic = std.debug.panic;

const c = @import("c.zig").c;
const SDLE = @import("c.zig").SDLE;
const SDLEP = @import("c.zig").SDLEP;
const SDLTryErrorPrint = @import("c.zig").SDLTryErrorPrint;

const Bus = @import("gb_bus.zig");
const MMU = @import("gb_mmu.zig");
const CPU = @import("gb_cpu.zig");
const PPU = @import("gb_ppu.zig");
const APU = @import("gb_apu.zig");
const Cart = @import("gb_cart.zig");
const Timer = @import("gb_timer.zig");
const Joypad = @import("gb_joypad.zig");

const Video = @import("app_video.zig");
const Audio = @import("app_audio.zig");
const Input = @import("app_input.zig");

const BOOT = @embedFile("boot-dmg");

var ERAM = std.mem.zeroes([0x20000]u8); // max ram size regardless of cart/mapper (128KiB)
var WRAM = std.mem.zeroes([0x2000]u8);
var MEM_VIDEO = std.mem.zeroes([Video.SIZE_MEMORY]u8);

const SCREEN_SCALE = 5;
const WINDOW_W = 160 * SCREEN_SCALE;
const WINDOW_H = 144 * SCREEN_SCALE;
const PIXELFORMAT = c.SDL_PIXELFORMAT_RGBA8888;

// FIXME: don't really like that renderer is disconnected from the stuff actually
//  calling render functions, should actually integrate them properly, especially
//  when moving to add UI. for now just making it fully separated because it's a
//  bit simpler than kinda-but-fake-and-actually-not-really connected
const Renderer = struct {
    window: *c.SDL_Window,
    renderer: *c.SDL_Renderer,

    pub fn init() !Renderer {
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

    game: []u8,

    rd: Renderer,
    video: Video,
    audio: Audio,
    input: Input,

    time: i64,
    time_dt: i64,

    gb_bus: Bus,
    gb_cpu: CPU,
    gb_ppu: PPU,
    gb_apu: APU,
    gb_cart: Cart, // TODO: relocate
    gb_timer: Timer,

    step_mode: StepMode,
    debug_step_mode: StepMode, // storage of last debug-related step mode for auto-selection
    debug_uncap_framerate: bool,
    debug_show_vram: bool,
    debug_print1: bool,
    debug_print2: bool,

    const StepMode = enum { playing, stopped, tcycle, mcycle, instruction, rd_pixel, rd_line, rd_frame, ppu_oamsearch };

    pub fn init(self: *App, game_path: []const u8) c.SDL_AppResult {
        self.gpa = .{};
        self.alloc = self.gpa.allocator();

        // LOAD GAME

        var game_f = std.fs.cwd().openFile(game_path, .{}) catch |e| {
            std.debug.print("openFile({s}): {t}", .{ game_path, e });
            return c.SDL_APP_SUCCESS;
        };
        defer game_f.close();
        const game_size = game_f.getEndPos() catch |e| {
            std.debug.print("getEndPos({s}): {t}", .{ game_path, e });
            return c.SDL_APP_SUCCESS;
        };
        self.game = self.alloc.alloc(u8, game_size) catch |e| {
            std.debug.print("alloc({s}): {t}", .{ game_path, e });
            return c.SDL_APP_SUCCESS;
        };
        _ = game_f.readAll(self.game) catch |e| {
            std.debug.print("readAll({s}): {t}", .{ game_path, e });
            return c.SDL_APP_SUCCESS;
        };

        // APP

        self.time = 0;

        self.gb_cart = .init_auto(self.game, &ERAM);
        self.gb_cpu = .init(&self.gb_bus.mmu);
        self.gb_ppu = .init(&self.gb_bus.mmu);
        self.gb_apu = .init(&self.gb_bus.mmu);
        self.gb_timer = .init(&self.gb_bus.mmu);
        self.gb_bus = .init(
            &self.gb_cpu,
            &self.gb_ppu,
            &self.gb_apu,
            &self.gb_timer,
            &self.input.joypad,
            &self.gb_cart,
            &WRAM,
            BOOT,
        );

        // SDL VIDEO INIT

        c.SDL_SetMainReady();
        SDLEP(c.SDL_SetAppMetadata("GGBX", "0.0.0", "com.galeforce.ggbx"));
        SDLEP(c.SDL_Init(c.SDL_INIT_VIDEO | c.SDL_INIT_AUDIO | c.SDL_INIT_GAMEPAD));

        self.rd = Renderer.init() catch |e| panic("initializing RenderData failed: {t}", .{e});
        self.audio = .init(self);
        self.video = .init(self.rd.renderer, &MEM_VIDEO, &self.gb_ppu);
        self.input = .init(&self.gb_bus.mmu);

        // TODO: option to skip boot rom by setting initial values instead of fast forward
        // FIXME: remove, for testing
        // FIXME: enabling this crashes the emulator
        // skip boot sequence for now
        //while (self.gb_cpu.PC != 0x100) try self.gb_bus.tick();

        self.step_mode = .playing;
        self.debug_step_mode = .rd_frame;
        self.debug_uncap_framerate = false;
        self.debug_show_vram = false;
        self.debug_print1 = false;
        self.debug_print2 = false;

        return c.SDL_APP_CONTINUE;
    }

    pub fn deinit(self: *App) void {
        self.rd.deinit();
        self.alloc.free(self.game);
    }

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
    /// callback for stream instance stored in app.audio.stream
    pub fn cb_audio_stream(
        data: ?*anyopaque,
        _: ?*c.SDL_AudioStream,
        addtl_amount: c_int,
        _: c_int, // total_amount
    ) callconv(.c) void {
        const self: *App = @ptrCast(@alignCast(data.?));

        var pushed: c_int = 0;
        switch (self.step_mode) {
            .stopped,
            => {},
            .playing,
            => while (pushed < addtl_amount) self.advance_to_apu_frame(&pushed),
            .tcycle,
            => _ = self.advance_to_tcycle(&pushed),
            .mcycle,
            => _ = self.advance_to_mcycle(&pushed),
            .instruction,
            => _ = self.advance_to_instruction(&pushed),
            .rd_frame,
            => self.advance_to_rd_frame_maybe(&pushed, addtl_amount),
            .rd_line,
            => self.advance_to_rd_line_maybe(&pushed, addtl_amount),
            .rd_pixel,
            => self.advance_to_rd_pixel_maybe(&pushed, addtl_amount),
            .ppu_oamsearch,
            => self.advance_to_ppu_oamsearch_maybe(&pushed, addtl_amount),
        }
    }

    pub fn set_debug_step(self: *App, mode: StepMode) void {
        self.step_mode = mode;
        self.debug_step_mode = mode;
    }

    /// advance one t-cycle, while capturing its audio samples
    /// @return      audio frames pushed to sound engine (due to accumulation cycling)
    pub fn advance_one_tcycle(self: *App) c_int {
        self.gb_bus.tick();
        const samples = self.gb_apu.sample(); // TODO: FIR filter?
        return self.audio.sample_accumulate(samples.L, samples.R);
    }

    pub fn advance_to_tcycle(self: *App, samples: *c_int) void {
        assert(self.step_mode == .tcycle);
        samples.* += self.advance_one_tcycle();
        self.step_mode = .stopped;
    }

    pub fn advance_to_mcycle(self: *App, samples: *c_int) void {
        assert(self.step_mode == .mcycle);
        const cycles = 4 - self.gb_bus.clock % 4;
        for (0..cycles) |_| samples.* += self.advance_one_tcycle();
        self.step_mode = .stopped;
    }

    pub fn advance_to_apu_frame(self: *App, samples: *c_int) void {
        const current_apu_frame = self.gb_apu.info_count_frame;
        while (self.gb_apu.info_count_frame <= current_apu_frame)
            samples.* += self.advance_one_tcycle();
    }

    pub inline fn advance_to_instruction(self: *App, samples: *c_int) void {
        self.advance_by_counter(.instruction, &self.gb_cpu.info_count_instructions, samples);
    }

    pub inline fn advance_to_rd_frame_maybe(self: *App, samples: *c_int, max_samples: c_int) void {
        self.advance_by_counter_maybe(.rd_frame, &self.gb_ppu.info_count_render_frames, samples, max_samples);
    }

    pub inline fn advance_to_rd_line_maybe(self: *App, samples: *c_int, max_samples: c_int) void {
        self.advance_by_counter_maybe(.rd_line, &self.gb_ppu.info_count_render_lines, samples, max_samples);
    }

    pub inline fn advance_to_rd_pixel_maybe(self: *App, samples: *c_int, max_samples: c_int) void {
        self.advance_by_counter_maybe(.rd_pixel, &self.gb_ppu.info_count_put_pixel, samples, max_samples);
    }

    pub inline fn advance_to_ppu_oamsearch_maybe(self: *App, samples: *c_int, max_samples: c_int) void {
        self.advance_by_counter_maybe(.ppu_oamsearch, &self.gb_ppu.info_count_oam_search, samples, max_samples);
    }

    pub fn advance_by_counter(
        self: *App,
        comptime mode: StepMode,
        counter: *const u64,
        samples: *c_int,
    ) void {
        assert(self.step_mode == mode);
        const current_count = counter.*;
        while (counter.* <= current_count)
            samples.* += self.advance_one_tcycle();
        self.step_mode = .stopped;
    }

    pub fn advance_by_counter_maybe(
        self: *App,
        comptime mode: StepMode,
        counter: *const u64,
        samples: *c_int,
        max_samples: c_int,
    ) void {
        assert(self.step_mode == mode);
        const current_count = counter.*;
        while (samples.* < max_samples) {
            samples.* += self.advance_one_tcycle();
            if (counter.* > current_count) {
                @branchHint(.unlikely);
                self.step_mode = .stopped;
                break;
            }
        }
    }
};

var APP: App = undefined;

// FIXME: gives panic-style dump on invalid filename, should just print and return
pub export fn SDL_AppInit(app: **App, argc: c_int, argv: [*][:0]u8) c.SDL_AppResult {
    if (argc < 2 or (!std.mem.endsWith(u8, argv[1], ".gb") and !std.mem.endsWith(u8, argv[1], ".gbc"))) {
        std.debug.print("invalid or missing game path (arg1)\n", .{});
        return c.SDL_APP_SUCCESS;
    }

    app.* = &APP;
    return APP.init(argv[1]);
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
                c.SDL_SCANCODE_1 => if (event.key.down) app.set_debug_step(.rd_frame),
                c.SDL_SCANCODE_2 => if (event.key.down) app.set_debug_step(.rd_line),
                c.SDL_SCANCODE_3 => if (event.key.down) app.set_debug_step(.rd_pixel),
                c.SDL_SCANCODE_4 => if (event.key.down) app.set_debug_step(.instruction),
                c.SDL_SCANCODE_5 => if (event.key.down) app.set_debug_step(.ppu_oamsearch),
                c.SDL_SCANCODE_6 => if (event.key.down) app.set_debug_step(.mcycle),
                c.SDL_SCANCODE_7 => if (event.key.down) app.set_debug_step(.tcycle),
                c.SDL_SCANCODE_SPACE => if (event.key.down) {
                    app.step_mode = app.debug_step_mode;
                },
                c.SDL_SCANCODE_RETURN => if (event.key.down) {
                    app.step_mode = if (app.step_mode == .stopped) .playing else .stopped;
                },
                c.SDL_SCANCODE_LSHIFT => if (event.key.down) {
                    app.debug_show_vram = !app.debug_show_vram;
                },
                c.SDL_SCANCODE_P => app.debug_print1 = event.key.down,
                c.SDL_SCANCODE_U => app.debug_print2 = event.key.down,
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
    var time: i64 = undefined;
    SDLEP(c.SDL_GetCurrentTime(&time));
    app.time_dt = time - app.time;
    app.time = time;

    if (app.debug_print1) {
        app.debug_print1 = false;
        std.log.debug("debug_print", .{});
        std.debug.print("  Cycle={d}", .{app.gb_bus.clock});
        std.debug.print("  {f}\n", .{app.gb_cpu});
    }
    if (app.debug_print2) {
        app.debug_print2 = false;
        std.debug.print("  WRAM\n", .{});
        for (0..0x80) |i| {
            std.debug.print("  ", .{});
            for (0..0x20) |j| std.debug.print("{X:0>2} ", .{app.gb_bus.WRAM[i * 0x20 + j]});
            std.debug.print("\n", .{});
        }
        //std.debug.print("  OBP: {f} {f}\n", .{ app.gb_ppu.OBP[0], app.gb_ppu.OBP[0] });
        //std.debug.print("  oam_data\n", .{});
        //for (0..5) |i| {
        //    std.debug.print("  [{d:0>2}] {f}", .{ i, &app.gb_ppu.fetch_ob_oam_data[i] });
        //    std.debug.print("    [{d:0>2}] {f}", .{ i + 5, &app.gb_ppu.fetch_ob_oam_data[i + 5] });
        //    std.debug.print("\n", .{});
        //}
        //std.debug.print("  OAM\n", .{});
        //for (0..20) |i| {
        //    const oam_j = @as(*align(1) PPU.Object, @ptrCast(@alignCast(&app.gb_bus.OAM[i * 4])));
        //    const oam_k = @as(*align(1) PPU.Object, @ptrCast(@alignCast(&app.gb_bus.OAM[(i + 20) * 4])));
        //    std.debug.print("  [{d:0>2}] {f}", .{ i, oam_j });
        //    std.debug.print("    [{d:0>2}] {f}", .{ i + 20, oam_k });
        //    std.debug.print("\n", .{});
        //}
    }

    SDLEP(c.SDL_SetRenderDrawColor(app.rd.renderer, 0x00, 0x00, 0x22, 0xFF));
    SDLEP(c.SDL_RenderClear(app.rd.renderer));
    defer SDLEP(c.SDL_RenderPresent(app.rd.renderer));

    // TODO: blocking here at all causes huge lag in debug builds that stops the
    //  rendering for up to seconds at a time, even for trivially short tasks such
    //  as a ~5KiB memcpy. for this reason the emu core api is changed to a
    //  lockless and callback-less approach, but in theory blocking could be used
    //  to guarantee rendering at exactly vblank or such, so doing this in a way
    //  that doesn't stall still needs to be investigated
    //SDLEP(c.SDL_LockAudioStream(app.audio.stream));
    //defer SDLEP(c.SDL_UnlockAudioStream(app.audio.stream));

    // the ppu impl uses an implicit backbuffer, so even though rendering and
    // emulation are threaded we just copy without a lock/barrier, because we
    // assume that the actual pixel creation will never catch up to our position
    // in the frontbuffer during the copy
    app.video.copy_buffers(app.step_mode != .playing);

    app.video.draw_screen(app.rd.renderer, 0, 0, SCREEN_SCALE);
    if (app.debug_show_vram) {
        app.video.draw_tiles(app.rd.renderer, 0, 0, 1);
        app.video.draw_tilemaps(app.rd.renderer, 0, 192, 1);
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
