const APU = @This();

const std = @import("std");
const assert = std.debug.assert;
const panic = std.debug.panic;

const Memory = @import("gb_memory.zig");
const BusIO = Memory.BusIO;
const BusIOVTable = Memory.BusIO.BusIOVTable;

vtbl: *const VTable,
bus: BusIO,
mem: *Memory,

Timer: u3,

Control: MasterControl,
VP1: VoicePulse,
VP2: VoicePulse,
VWv: VoiceWave,
VNs: VoiceNoise,

// reference information for users to track
info_count_frame: u64,
info_frame_start_div: u8,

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

pub fn init(vtbl: *const VTable, mem: *Memory) APU {
    return APU{
        .vtbl = vtbl,
        .bus = .{ .vtbl = &BusVtbl },
        .mem = mem,
        .Timer = 0,
        .Control = @bitCast(@as(u24, 0)),
        .VP1 = .init(true),
        .VP2 = .init(false),
        .VWv = .init(),
        .VNs = .init(),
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

pub fn sample(self: *APU) struct { L: u8, R: u8 } {
    var s: u8 = 0x80; // silence point is at 128 for u8 sound sample
    s += self.VP1.sample();
    s += self.VP2.sample();
    s += self.VWv.sample();
    s += self.VNs.sample();
    return .{ .L = s, .R = s };
}

// TODO: interface for output implementers
pub const VTable = struct {
    pub const NullVTable = VTable{};
};

// FIXME: possibly use metaprogramming to comptime switch on enabling sweep register/functionality
pub const VoicePulse = struct {
    Enable: bool,
    Trigger: bool, // FIXME: remove? this is not actually read from (i think), even internally
    Volume: u4,
    Period: Period(3), // phase = duty cycle step
    Sweep: Sweep,
    Length: Length(6),
    Envelope: Envelope,
    DutyCycle: u2,

    const DutyCycleLUT = [4][8]u1{
        [8]u1{ 0, 0, 0, 0, 0, 0, 0, 1 },
        [8]u1{ 1, 0, 0, 0, 0, 0, 0, 1 },
        [8]u1{ 1, 0, 0, 0, 0, 1, 1, 1 },
        [8]u1{ 0, 1, 1, 1, 1, 1, 1, 0 },
    };

    pub fn init(use_sweep: bool) VoicePulse {
        _ = use_sweep;
        return VoicePulse{
            .Enable = false, // FIXME: confirm whether channels are initially enabled or disabled
            .Trigger = false,
            .Period = .init,
            .Volume = 0,
            .Sweep = .init,
            .Length = .init,
            .Envelope = .init,
            .DutyCycle = 0,
        };
    }

    // t-cycles; should be DIV-APU cycles, need to fix Period
    pub fn tick(self: *VoicePulse, fs: FrameSequence) void {
        _ = self.Period.tick(fs);
        self.Length.tick(fs, &self.Enable);
        self.Envelope.tick(fs, &self.Volume);
        //if (self.SweepFunctionalityEnabled) self.Sweep.tick(fs);
    }

    fn trigger(self: *VoicePulse) void {
        // FIXME: check whether Enable should not be set if DAC is off, or if DAC
        //  is just an override and they don't care about each other
        self.Enable = true;
        self.Period.trigger(false);
        self.Length.trigger();
        self.Envelope.trigger(&self.Volume);
        //self.Sweep.trigger();
    }

    pub fn sample(self: *VoicePulse) u4 {
        if (!self.Enable) return 0;

        // 15/255 is plenty loud, so just not bothering with remapping and handling
        // overflows and all that; possibly add volume at app-level if needed
        return self.Volume * DutyCycleLUT[self.DutyCycle][self.Period.Phase];
    }

    // FIXME: confirm whether write-only bits should be read as 1s or 0s
    pub fn read(self: *VoicePulse, index: u16) u8 {
        return switch (index) {
            0 => self.Sweep.read(),
            1 => (@as(u8, self.DutyCycle) << 6) | 0x3F, // length timer write-only
            2 => self.Envelope.read(),
            3 => 0xFF, // frequency write-only
            4 => 0xBF | (@as(u8, 0x40) * @intFromBool(self.Length.Enable)), // trigger and frequency write-only
            else => unreachable,
        };
    }

    pub fn write(self: *VoicePulse, index: u16, value: u8) void {
        switch (index) {
            0 => self.Sweep.write(value),
            // TODO: turn DAC off if NR12 bits 3-7 all 0 on write
            2 => self.Envelope.write(value),
            1 => {
                self.DutyCycle = @truncate(value >> 6);
                self.Length.update_length(@truncate(value));
            },
            3 => self.Period.Frequency = (self.Period.Frequency & 0x700) | value,
            4 => {
                self.Period.Frequency = (self.Period.Frequency & 0xFF) | (@as(u11, value & 0b111) << 8);
                self.Length.Enable = value & MASK_LENGTH_ENABLE > 0;
                self.Trigger = value & MASK_TRIGGER > 0;
                if (self.Trigger) self.trigger();
            },
            else => unreachable,
        }
    }
};

// TODO: "obscure behaviour" wrt wave-ram memory accesses when the wave channel
//  is enabled vs disabled (and DMG vs non-DMG)
pub const VoiceWave = struct {
    Enable: bool,
    Trigger: bool, // FIXME: remove, no need to store?
    // FIXME: "connect" DACEnable to actual DAC? apparently DAC enable is always
    //  (NRx2 & 0xF8), but for wave channel only it is controlled by this bool (NR30 & 0x80)
    DACEnable: bool,
    BufferedSample: u4,
    VolumeShift: u2,
    Period: Period(5), // phase = wave ram step
    Length: Length(8),
    RAM: [0x10]u8,

    pub fn init() VoiceWave {
        return VoiceWave{
            .Enable = false, // FIXME: confirm whether channels are initially enabled or disabled
            .Trigger = false,
            .DACEnable = true, // FIXME: confirm whether DAC initially enabled or disabled
            .BufferedSample = 0,
            .VolumeShift = 0,
            .Period = .init,
            .Length = .init,
            .RAM = std.mem.zeroes([0x10]u8),
        };
    }

    // t-cycles; should be DIV-APU cycles, need to change Period
    pub fn tick(self: *VoiceWave, fs: FrameSequence) void {
        if (self.Period.tick(fs)) {
            // upper nibble first, so sample2->sample1 bit order
            const s = self.RAM[self.Period.Phase / 2];
            self.BufferedSample = if (self.Period.Phase % 2 == 0) @truncate(s >> 4) else @truncate(s);
        }
        self.Length.tick(fs, &self.Enable);
    }

    fn trigger(self: *VoiceWave) void {
        // FIXME: check whether Enable should not be set if DAC is off, or if DAC
        //  is just an override and they don't care about each other
        self.Enable = true;
        self.Period.trigger(true);
        self.Length.trigger();
    }

    pub fn sample(self: *VoiceWave) u4 {
        if (!self.Enable or !self.DACEnable or self.VolumeShift == 0) return 0;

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
                self.Trigger = value & MASK_TRIGGER > 0;
                if (self.Trigger) self.trigger();
            },
            else => unreachable,
        }
    }
};

pub const VoiceNoise = struct {
    Enable: bool,
    Trigger: bool, // FIXME: remove? this is not actually read from (i think), even internally
    Volume: u4,
    Length: Length(6),
    Envelope: Envelope,
    LFSR: LFSR,

    pub fn init() VoiceNoise {
        return VoiceNoise{
            .Enable = false, // FIXME: confirm whether channels are initially enabled or disabled
            .Trigger = false,
            .Volume = 0,
            .Length = .init,
            .Envelope = .init,
            .LFSR = .init,
        };
    }

    // t-cycles; should be DIV-APU cycles, need to fix Period and LFSR
    pub fn tick(self: *VoiceNoise, fs: FrameSequence) void {
        self.LFSR.tick();
        self.Length.tick(fs, &self.Enable);
        self.Envelope.tick(fs, &self.Volume);
    }

    fn trigger(self: *VoiceNoise) void {
        // FIXME: check whether Enable should not be set if DAC is off, or if DAC
        //  is just an override and they don't care about each other
        self.Enable = true;
        self.Length.trigger();
        self.Envelope.trigger(&self.Volume);
        self.LFSR.trigger();
    }

    pub fn sample(self: *VoiceNoise) u4 {
        if (!self.Enable) return 0;

        // 15/255 is plenty loud, so just not bothering with remapping and handling
        // overflows and all that; possibly add volume at app-level if needed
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
                self.Trigger = value & MASK_TRIGGER > 0;
                if (self.Trigger) self.trigger();
            },
            else => unreachable,
        }
    }
};

/// NR10
pub const Sweep = struct {
    R: packed struct(u8) {
        Shift: u3,
        Direction: u1,
        Period: u3, // NOTE: not re-read by hardware until sweep iteration completes, or channel triggered
        ___1: u1,
    },

    pub const init = std.mem.zeroes(Sweep);

    pub fn tick(self: *Sweep, fs: FrameSequence) void {
        _ = self;
        _ = fs;
        //if (fs.S > 0 and self.SweepEnabled and self.SweepPeriod > 0) sweep: {
        //    const sweep_iter_value = self.R.Frequency / (@as(u11, 1) << self.R.SweepShift);
        //    if (self.R.SweepDirection == 0 and 0x7FF - self.R.Frequency < sweep_iter_value) {
        //        self.Enable = false;
        //        break :sweep;
        //    }
        //    self.SweepTimer +%= 1;
        //    if (self.SweepTimer == 0) {
        //        self.SweepPeriod = self.R.SweepPeriod;
        //        // yes, 0 is positive even though volume direction 0 is negative
        //        switch (self.R.SweepDirection) {
        //            0 => self.R.Frequency +|= sweep_iter_value,
        //            1 => self.R.Frequency -|= sweep_iter_value,
        //        }
        //        self.reset_frequency_timer();
        //    }
        //}
    }

    pub fn trigger(self: *Sweep) void {
        _ = self;
        //// sweep
        //if (self.SweepFunctionalityEnabled) {
        //    self.SweepFrequency = self.R.Frequency;
        //    self.SweepTimer = 0;
        //    self.SweepEnabled = self.R.SweepPeriod != 0 or self.R.SweepShift != 0;
        //    if (self.R.SweepShift != 0) _ = 0; // FIXME: calc stuff
        //}
    }

    pub fn read(self: *const Sweep) u8 {
        return @bitCast(self.R);
    }

    pub fn write(self: *Sweep, value: u8) void {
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
