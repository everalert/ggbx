const Audio = @This();

const std = @import("std");
const assert = std.debug.assert;
const panic = std.debug.panic;

const c = @import("c.zig").c;
const SDLE = @import("c.zig").SDLE;
const SDLEP = @import("c.zig").SDLEP;
const SDLTryErrorPrint = @import("c.zig").SDLTryErrorPrint;

const App = @import("main.zig").App;
const Memory = @import("gb_memory.zig");

mem: *Memory,

stream: *c.SDL_AudioStream,

out_sample_buffer: [OUT_BUFFER_SIZE * OUT_BUFFER_COUNT]f32,
out_sample_count: usize,
out_sample_start: usize,
in_sampleL: f32,
in_sampleR: f32,
in_sample_count: usize,

const OUT_FREQUENCY: c_int = 0x8000; // use 32KiHz(0x8000) for GB clock divisibility
const OUT_FREQUENCY_U: usize = OUT_FREQUENCY;
const OUT_BUFFER_SAMPLES = OUT_FREQUENCY_U / 512; // try to match APU-DIV cycle
const OUT_BUFFER_SIZE = OUT_BUFFER_SAMPLES * 2;
const OUT_BUFFER_COUNT = 2;
const OUT_SAMPLES_TOTAL = OUT_BUFFER_SAMPLES * OUT_BUFFER_COUNT;

/// input samples per output sample
const IN_PERIOD: c_int = @divTrunc(0x400000, OUT_FREQUENCY);
const IN_PERIOD_U: usize = @intCast(IN_PERIOD);

// FIXME: technically, the audio device may not actually give you the spec you
//  asked for. need to validate the spec after opening the stream, and size the
//  sample buffer, input period, etc. appropriately
// FIXME: the audio pops when emulation starts/ends (separately to the timing
//  related pops below), also need to fix this
pub fn init(app: *App, mem: *Memory) Audio {
    const stream = SDLEP(c.SDL_OpenAudioDeviceStream(
        c.SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK,
        &c.SDL_AudioSpec{ .channels = 2, .format = c.SDL_AUDIO_F32, .freq = OUT_FREQUENCY },
        App.cb_audio_stream, // App controls this because overall functionality is timed against audio
        app,
    ));

    SDLEP(c.SDL_ResumeAudioStreamDevice(stream));

    return Audio{
        .mem = mem,
        .stream = stream,
        .out_sample_buffer = undefined,
        .out_sample_count = 0,
        .out_sample_start = 0,
        .in_sampleL = 0,
        .in_sampleR = 0,
        .in_sample_count = 0,
    };
}

// one per t-cycle
/// @return     number of bytes sent to the playback engine
pub fn sample_accumulate(self: *Audio, L: f32, R: f32) c_int {
    self.in_sampleL += L;
    self.in_sampleR += R;
    self.in_sample_count += 1;

    if (self.in_sample_count % IN_PERIOD_U > 0) return 0;

    // commit the currently accumulated input samples to the output buffer as a
    // single output sample

    const i = self.out_sample_count * 2;
    self.out_sample_buffer[i + 0] = self.in_sampleL / @as(f32, @floatFromInt(self.in_sample_count));
    self.out_sample_buffer[i + 1] = self.in_sampleR / @as(f32, @floatFromInt(self.in_sample_count));
    self.out_sample_count += 1;
    self.in_sample_count = 0;
    self.in_sampleL = 0;
    self.in_sampleR = 0;

    if (self.out_sample_count % OUT_BUFFER_SAMPLES > 0) return 0;

    // output the currently queued samples to the audio playback engine and clear
    // the output buffer

    const samples = self.out_sample_buffer[self.out_sample_start * 2 .. self.out_sample_count * 2];
    const data = std.mem.sliceAsBytes(samples);
    SDLEP(c.SDL_PutAudioStreamData(self.stream, data.ptr, @intCast(data.len)));

    self.out_sample_start = (self.out_sample_start + OUT_BUFFER_SAMPLES) % OUT_SAMPLES_TOTAL;
    self.out_sample_count = self.out_sample_start;

    // FIXME: no idea why outputting 0 is the only thing that eliminates* the
    //  audible buzzing, but i cbf continuing to figure this out for the time
    //  being. in theory, the function that calls this is expecting to know
    //  how many bytes are pushed to the audio engine so it knows when to stop,
    //  and telling it 0 at all times should lock it up entirely; need to figure
    //  out why this works and actually solve the timing problem properly
    //return @intCast(data.len);
    return 0;
}
