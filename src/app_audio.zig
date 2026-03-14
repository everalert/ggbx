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

out_sample_buffer: [OUT_BUFFER_SIZE]u8,
out_sample_count: usize,
in_sampleL: usize,
in_sampleR: usize,
in_sample_count: usize,

// (32KiHz / gb_audio_frames_per_second(512)) * channels(2)
// 64 samples per gb audio frame per channel
const OUT_FREQUENCY: c_int = 0x8000; // 32KiHz for GB clock divisibility
const OUT_BUFFER_SIZE = @divExact(OUT_FREQUENCY, 512) * 2;

// 128 t-cycles (= input samples) per output sample @ 32KiHz
/// input samples per output sample
const IN_PERIOD: c_int = @divExact(0x400000, OUT_FREQUENCY);
const IN_PERIOD_U: usize = @intCast(IN_PERIOD);

pub fn init(app: *App, mem: *Memory) Audio {
    const stream = SDLEP(c.SDL_OpenAudioDeviceStream(
        c.SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK,
        &.{ .channels = 2, .format = c.SDL_AUDIO_U8, .freq = OUT_FREQUENCY },
        App.cb_audio_stream, // App controls this because overall functionality is timed against audio
        app,
    ));
    SDLEP(c.SDL_ResumeAudioStreamDevice(stream));

    return Audio{
        .mem = mem,
        .stream = stream,
        .out_sample_buffer = undefined,
        .out_sample_count = 0,
        .in_sampleL = 0,
        .in_sampleR = 0,
        .in_sample_count = 0,
    };
}

/// @return     number of bytes sent to the playback engine
pub fn sample_accumulate(self: *Audio, L: u8, R: u8) c_int {
    self.in_sampleL +|= L;
    self.in_sampleR +|= R;
    self.in_sample_count += 1;

    return if (self.in_sample_count % IN_PERIOD_U == 0) self.sample_buffer_push() else 0;
}

/// output sound to the playback engine up to the currently accumulated sample,
/// in cases where the audio playback needs to be committed up to a certain point,
/// such as when pausing emulation at a specific cycle. WARN: because this adds
/// discontinuity in the sample pacing, it should only be used in a "force stop"
/// situation where it is known that silence will follow. consider not using it
/// at all, and allowing the excess to play after re-starting emulation.
/// @return     number of bytes sent to the playback engine
pub fn sample_consolidate(self: *Audio) c_int {
    var b: c_int = 0;
    b += self.sample_buffer_push();
    b += self.sample_buffer_send();
    return b;
}

/// commit the currently accumulated input samples to the output buffer as a
/// single output sample
/// @return     number of bytes sent to the playback engine
pub fn sample_buffer_push(self: *Audio) c_int {
    if (self.in_sample_count == 0) return 0;

    const i = self.out_sample_count * 2;
    self.out_sample_buffer[i + 0] = @truncate(self.in_sampleL / self.in_sample_count);
    self.out_sample_buffer[i + 1] = @truncate(self.in_sampleR / self.in_sample_count);
    self.out_sample_count += 1;
    self.in_sample_count = 0;
    self.in_sampleL = 0;
    self.in_sampleR = 0;

    return if (self.out_sample_count * 2 == self.out_sample_buffer.len) self.sample_buffer_send() else 0;
}

/// output the currently queued samples to the audio playback engine and clear
/// the output buffer. does NOT commit input samples currently in flight; to
/// commit and send, use `sample_consolidate`.
/// @return     number of bytes sent to the playback engine
pub fn sample_buffer_send(self: *Audio) c_int {
    defer self.out_sample_count = 0;
    SDLEP(c.SDL_PutAudioStreamData(self.stream, &self.out_sample_buffer, @intCast(self.out_sample_count * 2)));
    return @intCast(self.out_sample_count);
}
