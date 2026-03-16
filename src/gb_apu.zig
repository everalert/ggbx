const APU = @This();

const std = @import("std");
const assert = std.debug.assert;
const panic = std.debug.panic;

const Memory = @import("gb_memory.zig");
const BusIO = Memory.BusIO;
const BusIOVTable = Memory.BusIO.BusIOVTable;

bus: BusIO,
mem: *Memory,

Timer: u3,

Control: MasterControl,
VP1: VoicePulse(true),
VP2: VoicePulse(false),
VWv: VoiceWave,
VNs: VoiceNoise,

// reference information for users to track
info_count_frame: u64,
info_frame_start_div: u8,

const DISABLED_SOUND_SAMPLE: u4 = 0;
const MASK_TRIGGER: u8 = 0x80;
const MASK_LENGTH_ENABLE: u8 = 0x40;
const MASK_DAC_ENABLE: u8 = 0x80;

// L=length S=sweep E=envelope
pub const FrameSequence = packed struct(u3) {
    L: u1,
    S: u1,
    E: u1,

    pub const none = std.mem.zeroes(FrameSequence);

    // TODO: remove? probably not necessary/potentially slower than just calculating
    pub const LUT = [8]FrameSequence{
        .{ .L = 1, .S = 0, .E = 0 },
        .{ .L = 0, .S = 0, .E = 0 },
        .{ .L = 1, .S = 1, .E = 0 },
        .{ .L = 0, .S = 0, .E = 0 },
        .{ .L = 1, .S = 0, .E = 0 },
        .{ .L = 0, .S = 0, .E = 0 },
        .{ .L = 1, .S = 1, .E = 0 },
        .{ .L = 0, .S = 0, .E = 1 },
    };
};

pub fn init(mem: *Memory) APU {
    return APU{
        .bus = .{ .vtbl = &BusVtbl },
        .mem = mem,
        .Timer = 0,
        .Control = @bitCast(@as(u24, 0)),
        .VP1 = .init,
        .VP2 = .init,
        .VWv = .init,
        .VNs = .init,
        .info_count_frame = 0,
        .info_frame_start_div = 0,
    };
}

// t-cycles
pub fn tick(self: *APU) void {
    const div = self.mem.read(0xFF04);
    var fs: FrameSequence = .none;

    // FIXME: don't just (div & 0b11111); apparently the "bit4 falling edge" part
    //  is important because it means if DIV is written to then whether or not
    //  this results in an APU clock depends on wether that bit was high, not
    //  if all bits up to it become 0
    // 512Hz; TODO: should be 6 bits in double-speed mode (CGB)
    if (div != self.info_frame_start_div and self.mem.read(0xFF04) & 0b11111 == 0) {
        self.Timer +%= 1;
        self.info_frame_start_div = div;
        self.info_count_frame += 1;
        fs = FrameSequence.LUT[self.Timer];
    }

    self.VP1.tick(fs);
    self.VP2.tick(fs);
    self.VWv.tick(fs);
    self.VNs.tick(fs);
}

pub fn sample(self: *APU) struct { L: f32, R: f32 } {
    var s: f32 = 0;
    if (self.VP1.dac_enabled()) s += sample_to_f32(self.VP1.sample());
    if (self.VP2.dac_enabled()) s += sample_to_f32(self.VP2.sample());
    if (self.VWv.dac_enabled()) s += sample_to_f32(self.VWv.sample());
    if (self.VNs.dac_enabled()) s += sample_to_f32(self.VNs.sample());
    return .{ .L = s / 16, .R = s / 16 }; // NOTE: for now, s/16 to roughly match pre-f32 volume levels
}

/// 0..15 -> -1.0..+1.0
fn sample_to_f32(s: u4) f32 {
    return @as(f32, @floatFromInt(s)) * 2 / 15.0 - 1.0;
}

pub fn VoicePulse(use_sweep: bool) type {
    return struct {
        const VoicePulseT = @This();

        Enable: bool,
        Volume: u4,
        Period: Period(3), // phase = duty cycle step
        Sweep: if (use_sweep) Sweep else void,
        Length: Length(6),
        Envelope: Envelope,
        DutyCycle: u2,

        const DutyCycleLUT = [4][8]u1{
            [8]u1{ 0, 0, 0, 0, 0, 0, 0, 1 },
            [8]u1{ 1, 0, 0, 0, 0, 0, 0, 1 },
            [8]u1{ 1, 0, 0, 0, 0, 1, 1, 1 },
            [8]u1{ 0, 1, 1, 1, 1, 1, 1, 0 },
        };

        pub const init = VoicePulseT{
            .Enable = false, // FIXME: confirm whether channels are initially enabled or disabled
            .Period = .init,
            .Volume = 0,
            .Sweep = if (use_sweep) .init,
            .Length = .init,
            .Envelope = .init,
            .DutyCycle = 0,
        };

        // t-cycles; should be DIV-APU cycles, need to fix Period
        pub fn tick(self: *VoicePulseT, fs: FrameSequence) void {
            _ = self.Period.tick(fs);
            self.Length.tick(fs, &self.Enable);
            self.Envelope.tick(fs, &self.Volume);
            // FIXME: Sweep before or after Period tick? does it matter?
            if (use_sweep) self.Sweep.tick(fs, &self.Period.Frequency, &self.Enable);
        }

        pub fn dac_enabled(self: *VoicePulseT) bool {
            return (self.Envelope.R.Direction > 0) | (self.Envelope.R.Initial > 0);
        }

        fn trigger(self: *VoicePulseT) void {
            self.Enable = self.dac_enabled();
            self.Period.trigger(false);
            self.Length.trigger();
            self.Envelope.trigger(&self.Volume);
            if (use_sweep) self.Sweep.trigger(self.Period.Frequency, &self.Enable);
        }

        pub fn sample(self: *VoicePulseT) u4 {
            if (!self.Enable) return DISABLED_SOUND_SAMPLE;
            return self.Volume * DutyCycleLUT[self.DutyCycle][self.Period.Phase];
        }

        // FIXME: confirm whether write-only bits should be read as 1s or 0s
        pub fn read(self: *VoicePulseT, index: u16) u8 {
            return switch (index) {
                0 => if (use_sweep) self.Sweep.read() else 0xFF,
                1 => (@as(u8, self.DutyCycle) << 6) | 0x3F, // length timer write-only
                2 => self.Envelope.read(),
                3 => 0xFF, // frequency write-only
                4 => 0xBF | (@as(u8, 0x40) * @intFromBool(self.Length.Enable)), // trigger and frequency write-only
                else => unreachable,
            };
        }

        pub fn write(self: *VoicePulseT, index: u16, value: u8) void {
            switch (index) {
                0 => if (use_sweep) self.Sweep.write(value),
                1 => {
                    self.DutyCycle = @truncate(value >> 6);
                    self.Length.update_length(@truncate(value));
                },
                2 => self.Envelope.write(value),
                3 => self.Period.Frequency = (self.Period.Frequency & 0x700) | value,
                4 => {
                    self.Period.Frequency = (self.Period.Frequency & 0xFF) | (@as(u11, value & 0b111) << 8);
                    self.Length.Enable = value & MASK_LENGTH_ENABLE > 0;
                    if (value & MASK_TRIGGER > 0) self.trigger();
                },
                else => unreachable,
            }
        }
    };
}

// TODO: "obscure behaviour" wrt wave-ram memory accesses when the wave channel
//  is enabled vs disabled (and DMG vs non-DMG)
pub const VoiceWave = struct {
    Enable: bool,
    DACEnable: bool,
    BufferedSample: u4,
    VolumeShift: u2,
    Period: Period(5), // phase = wave ram step
    Length: Length(8),
    RAM: [0x10]u8,

    pub const init = VoiceWave{
        .Enable = false, // FIXME: confirm whether channels are initially enabled or disabled
        .DACEnable = true, // FIXME: confirm whether DAC initially enabled or disabled
        .BufferedSample = 0,
        .VolumeShift = 0,
        .Period = .init,
        .Length = .init,
        .RAM = std.mem.zeroes([0x10]u8),
    };

    // t-cycles; should be DIV-APU cycles, need to change Period
    pub fn tick(self: *VoiceWave, fs: FrameSequence) void {
        if (self.Period.tick(fs)) {
            // upper nibble first, so sample2->sample1 bit order
            const s = self.RAM[self.Period.Phase / 2];
            self.BufferedSample = if (self.Period.Phase % 2 == 0) @truncate(s >> 4) else @truncate(s);
        }
        self.Length.tick(fs, &self.Enable);
    }

    pub fn dac_enabled(self: *VoiceWave) bool {
        return self.DACEnable;
    }

    fn trigger(self: *VoiceWave) void {
        self.Enable = self.dac_enabled();
        self.Period.trigger(true);
        self.Length.trigger();
    }

    pub fn sample(self: *VoiceWave) u4 {
        if (!self.Enable or self.VolumeShift == 0) return DISABLED_SOUND_SAMPLE;
        return self.BufferedSample >> (self.VolumeShift - 1);
    }

    pub fn read(self: *VoiceWave, index: u16) u8 {
        return switch (index) {
            0 => 0x7F | (@as(u8, @intFromBool(self.DACEnable)) << 7),
            2 => 0x9F | (@as(u8, self.VolumeShift) << 5),
            1, 3 => 0xFF, // length timer and frequency write-only
            4 => 0xBF | (@as(u8, 0x40) * @intFromBool(self.Length.Enable)), // trigger and frequency write-only
            else => unreachable,
        };
    }

    pub fn write(self: *VoiceWave, index: u16, value: u8) void {
        switch (index) {
            0 => self.DACEnable = value & MASK_DAC_ENABLE > 0,
            2 => self.VolumeShift = @truncate(value >> 5),
            1 => self.Length.update_length(value),
            3 => self.Period.Frequency = (self.Period.Frequency & 0x700) | value,
            4 => {
                self.Period.Frequency = (self.Period.Frequency & 0xFF) | (@as(u11, value & 0b111) << 8);
                self.Length.Enable = value & MASK_LENGTH_ENABLE > 0;
                if (value & MASK_TRIGGER > 0) self.trigger();
            },
            else => unreachable,
        }
    }
};

pub const VoiceNoise = struct {
    Enable: bool,
    Volume: u4,
    Length: Length(6),
    Envelope: Envelope,
    LFSR: LFSR,

    pub const init = VoiceNoise{
        .Enable = false, // FIXME: confirm whether channels are initially enabled or disabled
        .Volume = 0,
        .Length = .init,
        .Envelope = .init,
        .LFSR = .init,
    };

    // t-cycles; should be DIV-APU cycles, need to fix Period and LFSR
    pub fn tick(self: *VoiceNoise, fs: FrameSequence) void {
        self.LFSR.tick();
        self.Length.tick(fs, &self.Enable);
        self.Envelope.tick(fs, &self.Volume);
    }

    pub fn dac_enabled(self: *VoiceNoise) bool {
        return (self.Envelope.R.Direction > 0) | (self.Envelope.R.Initial > 0);
    }

    fn trigger(self: *VoiceNoise) void {
        self.Enable = self.dac_enabled();
        self.Length.trigger();
        self.Envelope.trigger(&self.Volume);
        self.LFSR.trigger();
    }

    pub fn sample(self: *VoiceNoise) u4 {
        if (!self.Enable) return DISABLED_SOUND_SAMPLE;
        return self.Volume * @as(u1, @truncate(self.LFSR.Shifter));
    }

    // FIXME: confirm whether write-only bits should be read as 1s or 0s
    pub fn read(self: *VoiceNoise, index: u16) u8 {
        return switch (index) {
            0, 1 => 0xFF, // nothing in NR40, length timer write-only
            2 => self.Envelope.read(),
            3 => self.LFSR.read(),
            4 => 0xBF | (@as(u8, 0x40) * @intFromBool(self.Length.Enable)), // trigger write-only
            else => unreachable,
        };
    }

    pub fn write(self: *VoiceNoise, index: u16, value: u8) void {
        switch (index) {
            0 => {}, // nothing in NR40
            // TODO: turn DAC off if NR12 bits 3-7 all 0 on write
            1 => self.Length.update_length(@truncate(value)),
            2 => self.Envelope.write(value),
            3 => self.LFSR.write(value),
            4 => {
                self.Length.Enable = value & MASK_LENGTH_ENABLE > 0;
                if (value & MASK_TRIGGER > 0) self.trigger();
            },
            else => unreachable,
        }
    }
};

/// NR10
pub const Sweep = struct {
    Timer: usize,
    Enabled: bool,
    StoredFrequency: u11,
    R: Register,

    pub const Register = packed struct(u8) {
        Shift: u3,
        Direction: u1,
        Period: u3, // NOTE: not re-read by hardware until sweep iteration completes, or channel triggered
        ___1: u1,
    };

    pub const init = std.mem.zeroes(Sweep);

    pub fn tick(self: *Sweep, fs: FrameSequence, ch_frequency: *u11, ch_enable: *bool) void {
        if ((fs.S == 0) | !self.Enabled) return;

        // FIXME: confirm this happens every sequencer tick, or only on an iteration.
        //  gbdev and pandocs are inconsistent about what part of the procedure this
        //  happens in
        const next_f = self.frequency_next();
        if (overflow_check(next_f, ch_enable)) return;

        if (self.R.Period == 0) return;

        self.Timer -= 1;
        if (self.Timer > 0) return;
        self.Timer = self.R.Period;

        self.StoredFrequency = @truncate(next_f);
        ch_frequency.* = @truncate(next_f);

        _ = overflow_check(self.frequency_next(), ch_enable);
    }

    pub fn trigger(self: *Sweep, ch_frequency: u11, ch_enable: *bool) void {
        self.StoredFrequency = ch_frequency;
        self.Timer = self.R.Period;
        self.Enabled = (self.R.Period != 0) | (self.R.Shift != 0);
        if (self.R.Shift != 0) _ = overflow_check(self.frequency_next(), ch_enable);
    }

    fn frequency_next(self: *Sweep) u12 {
        return switch (self.R.Direction) {
            0 => @as(u12, self.StoredFrequency) + (self.StoredFrequency >> self.R.Shift),
            1 => @as(u12, self.StoredFrequency) - (self.StoredFrequency >> self.R.Shift),
        };
    }

    // @return      channel disable was triggered
    fn overflow_check(next_f: u12, ch_enable: *bool) bool {
        const disable = next_f >= 2048;
        ch_enable.* &= !disable;
        return disable;
    }

    pub fn read(self: *const Sweep) u8 {
        return @bitCast(self.R);
    }

    // FIXME: unsure if timer is set on any write, or only if going from period 0 to non-0
    pub fn write(self: *Sweep, value: u8) void {
        const next: Register = @bitCast(value);
        self.Timer = next.Period;
        self.R = @bitCast(value);
    }
};

/// NRx1(5:0), NRx4(6)
pub fn Length(bits: u16) type {
    const T = std.meta.Int(.unsigned, bits);
    return struct {
        const LengthT = @This();

        Timer: usize,
        Duration: T,
        Enable: bool,

        pub const init = std.mem.zeroes(LengthT);

        pub fn tick(self: *LengthT, fs: FrameSequence, ch_enable: *bool) void {
            if (fs.L > 0 and self.Enable and self.Timer > 0) {
                self.Timer -= 1;
                if (self.Timer == 0) ch_enable.* = false;
            }
        }

        pub fn trigger(self: *LengthT) void {
            if (self.Timer == 0) self.set_timer(0);
        }

        pub fn update_length(self: *LengthT, duration: T) void {
            self.Duration = duration;
            self.set_timer(duration);
        }

        pub fn set_timer(self: *LengthT, duration: T) void {
            self.Timer = @as(usize, std.math.maxInt(T)) + 1 - duration;
        }
    };
}

/// NRx2
pub const Envelope = struct {
    Timer: u3,
    R: packed struct(u8) {
        Period: u3,
        Direction: u1,
        Initial: u4,
    },

    pub const init = std.mem.zeroes(Envelope);

    pub fn tick(self: *Envelope, fs: FrameSequence, ch_volume: *u4) void {
        if (fs.E > 0 and self.R.Period != 0) {
            self.Timer -|= 1;
            if (self.Timer == 0) {
                self.Timer = self.R.Period;
                ch_volume.* = if (self.R.Direction == 0) ch_volume.* -| 1 else ch_volume.* +| 1;
            }
        }
    }

    // FIXME: confirm whether "envelope timer reset" means setting to 0, or
    //  setting to the period
    pub fn trigger(self: *Envelope, ch_volume: *u4) void {
        ch_volume.* = self.R.Initial;
        self.Timer = self.R.Period;
    }

    pub fn read(self: *const Envelope) u8 {
        return @bitCast(self.R);
    }

    pub fn write(self: *Envelope, value: u8) void {
        self.R = @bitCast(value);
    }
};

pub fn Period(phase_bits: u16) type {
    const PhaseT = std.meta.Int(.unsigned, phase_bits);
    return struct {
        const PeriodT = @This();

        Frequency: u11,
        Timer: usize,
        Phase: PhaseT,

        pub const init = PeriodT{ .Frequency = 0, .Timer = 4 * 2048, .Phase = 0 };

        // t-cycles; should be DIV-APU cycles like the others
        pub fn tick(self: *PeriodT, _: FrameSequence) bool {
            self.Timer -|= 1;
            if (self.Timer == 0) {
                self.Phase +%= 1;
                self.reset_timer();
                return true;
            }
            return false;
        }

        pub fn trigger(self: *PeriodT, comptime reset_phase: bool) void {
            if (reset_phase) self.Phase = 0;
            self.reset_timer();
        }

        fn reset_timer(self: *PeriodT) void {
            self.Timer = 4 * (@as(usize, 2048) - self.Frequency);
        }
    };
}

pub const LFSR = struct {
    Shifter: u16,
    Timer: usize,
    R: packed struct(u8) {
        Divider: u3,
        Width: u1, // 0=15bit 1=7bit
        Shift: u4,
    },

    pub const init = LFSR{ .Shifter = 0, .Timer = 0x80000, .R = @bitCast(@as(u8, 0)) };

    // FIXME: impl in terms of DIV-APU cycles? maybe not possible since smallest
    //  t-cycle period seems to be 8
    pub fn tick(self: *LFSR) void {
        self.Timer -|= 1;
        if (self.Timer == 0) {
            self.shift();
            self.reset_timer();
        }
    }

    pub fn trigger(self: *LFSR) void {
        self.Shifter = 0;
        //self.reset_timer();
    }

    pub fn shift(self: *LFSR) void {
        const next = @as(u1, @truncate((self.Shifter >> 1) ^ self.Shifter));
        const mask = @as(u16, 0x8000) + @as(u16, 0x0080) * self.R.Width;
        self.Shifter >>= 1;
        self.Shifter = (self.Shifter & ~mask) | (mask * ~next);
    }

    // FIXME: this timing matches some documentation, but may be wrong; noise
    //  sounds high-pitched in some cases (LA beach), and slightly off even
    //  in cases it sounds "right" (LA thunder, title schwing). more common
    //  timing formulas sound even more wrong; not entirely sure the problem
    //  isn't just the audio output folding the samples, but 32KHz should be
    //  enough to not fold most of it regardless of algorithm?
    pub fn reset_timer(self: *LFSR) void {
        const div: usize = self.R.Divider;
        const shf: u6 = self.R.Shift;
        self.Timer = @max(8, div << 4) << shf;
    }

    pub fn read(self: *const LFSR) u8 {
        return @bitCast(self.R);
    }

    pub fn write(self: *LFSR, value: u8) void {
        self.R = @bitCast(value);
    }
};

test "LFSR 7-bit sequence" {
    const sequence7 = [60]u16{
        0b1000000010000000, 0b1100000011000000, 0b1110000011100000, 0b1111000011110000,
        0b1111100011111000, 0b1111110011111100, 0b1111111011111110, 0b0111111101111111,
        0b1011111110111111, 0b1101111111011111, 0b1110111111101111, 0b1111011111110111,
        0b1111101111111011, 0b1111110111111101, 0b0111111001111110, 0b0011111100111111,
        0b1001111110011111, 0b1100111111001111, 0b1110011111100111, 0b1111001111110011,
        0b1111100111111001, 0b0111110001111100, 0b1011111010111110, 0b0101111101011111,
        0b1010111110101111, 0b1101011111010111, 0b1110101111101011, 0b1111010111110101,
        0b0111101001111010, 0b0011110100111101, 0b0001111000011110, 0b0000111100001111,
        0b1000011110000111, 0b1100001111000011, 0b1110000111100001, 0b0111000001110000,
        0b1011100010111000, 0b1101110011011100, 0b1110111011101110, 0b0111011101110111,
        0b1011101110111011, 0b1101110111011101, 0b0110111001101110, 0b0011011100110111,
        0b1001101110011011, 0b1100110111001101, 0b0110011001100110, 0b0011001100110011,
        0b1001100110011001, 0b0100110001001100, 0b1010011010100110, 0b0101001101010011,
        0b1010100110101001, 0b0101010001010100, 0b1010101010101010, 0b0101010101010101,
        0b0010101000101010, 0b0001010100010101, 0b0000101000001010, 0b0000010100000101,
    };

    var lfsr: LFSR = .init;
    lfsr.R.Width = 1;
    for (sequence7) |expected| {
        lfsr.shift();
        try std.testing.expectEqual(lfsr.Shifter, expected);
    }
}

test "LFSR 15-bit sequence" {
    const sequence15 = [60]u16{
        0b1000000000000000, 0b1100000000000000, 0b1110000000000000, 0b1111000000000000,
        0b1111100000000000, 0b1111110000000000, 0b1111111000000000, 0b1111111100000000,
        0b1111111110000000, 0b1111111111000000, 0b1111111111100000, 0b1111111111110000,
        0b1111111111111000, 0b1111111111111100, 0b1111111111111110, 0b0111111111111111,
        0b1011111111111111, 0b1101111111111111, 0b1110111111111111, 0b1111011111111111,
        0b1111101111111111, 0b1111110111111111, 0b1111111011111111, 0b1111111101111111,
        0b1111111110111111, 0b1111111111011111, 0b1111111111101111, 0b1111111111110111,
        0b1111111111111011, 0b1111111111111101, 0b0111111111111110, 0b0011111111111111,
        0b1001111111111111, 0b1100111111111111, 0b1110011111111111, 0b1111001111111111,
        0b1111100111111111, 0b1111110011111111, 0b1111111001111111, 0b1111111100111111,
        0b1111111110011111, 0b1111111111001111, 0b1111111111100111, 0b1111111111110011,
        0b1111111111111001, 0b0111111111111100, 0b1011111111111110, 0b0101111111111111,
        0b1010111111111111, 0b1101011111111111, 0b1110101111111111, 0b1111010111111111,
        0b1111101011111111, 0b1111110101111111, 0b1111111010111111, 0b1111111101011111,
        0b1111111110101111, 0b1111111111010111, 0b1111111111101011, 0b1111111111110101,
    };

    var lfsr: LFSR = .init;
    lfsr.R.Width = 0;
    for (sequence15) |expected| {
        lfsr.shift();
        try std.testing.expectEqual(lfsr.Shifter, expected);
    }
}

pub const MasterControl = packed struct(u24) {
    VolumeRt: Volume,
    VolumeLf: Volume,
    PanningRt: ChannelEnable,
    PanningLf: ChannelEnable,
    GlobalEnable: ChannelEnable,
    ___1: u3,
    AudioEnable: bool,

    // NOTE: VIN in this case is the direct-line audio coming from cartridge
    pub const Volume = packed struct(u4) {
        Volume: u3, // 0..7 maps to (1..8)/8
        VIN: bool, // voltage in, i.e. "actually hooked up/not muted"
    };

    pub const ChannelEnable = packed struct(u4) {
        Channel1: bool,
        Channel2: bool,
        Channel3: bool,
        Channel4: bool,
    };
};

//------------------------------------------------------------------------------
// MEMORY BUS

const BusVtbl: BusIOVTable = .{
    .read = bus_read,
    .write = bus_write,
};

// FIXME: confirm packed structs play nice with asBytes here

fn bus_read(b: *BusIO, addr: u16) u8 {
    assert((addr >= 0xFF10 and addr <= 0xFF26) or (addr >= 0xFF30 and addr < 0xFF40));
    const self: *APU = @alignCast(@fieldParentPtr("bus", b));
    return switch (addr) {
        0xFF10...0xFF14 => self.VP1.read(addr - 0xFF10),
        0xFF15...0xFF19 => self.VP2.read(addr - 0xFF15),
        0xFF1A...0xFF1E => self.VWv.read(addr - 0xFF1A),
        0xFF1F...0xFF23 => self.VNs.read(addr - 0xFF1F),
        0xFF24...0xFF26 => std.mem.asBytes(&self.Control)[addr - 0xFF24],
        0xFF30...0xFF3F => self.VWv.RAM[addr - 0xFF30],
        else => unreachable,
    };
}

// TODO: respect read-only bytes/bits
fn bus_write(b: *BusIO, addr: u16, value: u8) void {
    assert((addr >= 0xFF10 and addr <= 0xFF26) or (addr >= 0xFF30 and addr < 0xFF40));
    const self: *APU = @alignCast(@fieldParentPtr("bus", b));
    switch (addr) {
        0xFF10...0xFF14 => self.VP1.write(addr - 0xFF10, value),
        0xFF15...0xFF19 => self.VP2.write(addr - 0xFF15, value),
        0xFF1A...0xFF1E => self.VWv.write(addr - 0xFF1A, value),
        0xFF1F...0xFF23 => self.VNs.write(addr - 0xFF1F, value),
        0xFF24...0xFF26 => std.mem.asBytes(&self.Control)[addr - 0xFF24] = value,
        0xFF30...0xFF3F => self.VWv.RAM[addr - 0xFF30] = value,
        else => unreachable,
    }
}

//------------------------------------------------------------------------------

test {
    std.testing.refAllDecls(APU);
}
