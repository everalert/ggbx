const Audio = @This();

const std = @import("std");
const assert = std.debug.assert;
const panic = std.debug.panic;

const c = @import("c.zig").c;
const SDLE = @import("c.zig").SDLE;
const SDLEP = @import("c.zig").SDLEP;
const SDLTryErrorPrint = @import("c.zig").SDLTryErrorPrint;

const App = @import("main.zig").App; // TODO: separate "game boy" stuff from app
const Memory = @import("gb_memory.zig");

mem: *Memory,

stream: *c.SDL_AudioStream,

pub fn init(app: *App, mem: *Memory) Audio {
    const stream = SDLEP(c.SDL_OpenAudioDeviceStream(
        c.SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK,
        &.{ .channels = 2, .format = c.SDL_AUDIO_U8, .freq = 0x8000 }, // 32KiHz for GB clock divisibility
        App.cb_audio_stream,
        app,
    ));
    SDLEP(c.SDL_ResumeAudioStreamDevice(stream));

    return Audio{
        .mem = mem,
        .stream = stream,
    };
}
