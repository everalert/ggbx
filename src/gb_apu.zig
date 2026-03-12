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
IsFirstAudioFrameDIV: bool,
IsFirstAudioFrameTick: bool, // for users to know when to sync with audio frames

Control: MasterControl,
VP1: VoicePulse,
VP2: VoicePulse,
VWv: VoiceWave,
VNs: VoiceNoise,
WaveRAM: [0x10]u8,

const MASK_TRIGGER: u8 = 0x80;
const MASK_LENGTH_ENABLE: u8 = 0x40;

// L=length S=sweep E=envelope
pub const FrameSequence = packed struct(u3) { L: u1, S: u1, E: u1 };

// TODO: remove? probably not necessary/potentially slower than just calculating
pub const FrameSequencerLUT = [8]FrameSequence{
    .{ .L = 1, .S = 0, .E = 0 },
    .{ .L = 0, .S = 0, .E = 0 },
    .{ .L = 1, .S = 1, .E = 0 },
    .{ .L = 0, .S = 0, .E = 0 },
    .{ .L = 1, .S = 0, .E = 0 },
    .{ .L = 0, .S = 0, .E = 0 },
    .{ .L = 1, .S = 1, .E = 0 },
    .{ .L = 0, .S = 0, .E = 1 },
};

pub fn init(vtbl: *const VTable, mem: *Memory) APU {
    return APU{
        .vtbl = vtbl,
        .bus = .{ .vtbl = &BusVtbl },
        .mem = mem,
        .IsFirstAudioFrameTick = true,
        .IsFirstAudioFrameDIV = true,
        .Timer = 0,
        .Control = @bitCast(@as(u24, 0)),
        .VP1 = .init(true),
        .VP2 = .init(false),
        .VWv = @bitCast(@as(u40, 0)),
        .VNs = @bitCast(@as(u40, 0)),
        .WaveRAM = std.mem.zeroes([0x10]u8),
    };
}

pub fn tick(self: *APU) void {
    const div = self.mem.read(0xFF04);
    self.IsFirstAudioFrameTick = false;
    self.IsFirstAudioFrameDIV &= div % 2 == 0;

    var fs = FrameSequence{ .L = 0, .S = 0, .E = 0 };

    // 512Hz; TODO: should be 6 bits in double-speed mode (CGB)
    if (!self.IsFirstAudioFrameDIV and self.mem.read(0xFF04) & 0b11111 == 0) {
        self.Timer +%= 1;
        self.IsFirstAudioFrameTick = true; // TODO: figure out good duration; for now, once every 8192 t-cycles
        self.IsFirstAudioFrameDIV = true;
        fs = FrameSequencerLUT[self.Timer];
    }

    self.VP1.tick(fs);
    self.VP2.tick(fs);
}

pub fn sample(self: *APU) struct { L: u8, R: u8 } {
    var s: u8 = 0x80; // silence point is at 128 for u8 sound sample
    s += self.VP1.sample();
    s -= self.VP2.sample();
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
    Frequency: u11,
    Sweep: Sweep,
    Length: Length,
    Envelope: Envelope,
    PeriodTimer: usize,
    Phase: u3, // duty cycle step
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
            .Phase = 0,
            .Trigger = false,
            .Frequency = 0,
            .Volume = 0,
            .Enable = false, // FIXME: confirm whether channels are initially enabled or disabled
            .PeriodTimer = 4 * 2048,
            .Sweep = .init,
            .Length = .init,
            .Envelope = .init,
            .DutyCycle = 0,
        };
    }

    // t-cycles
    pub fn tick(self: *VoicePulse, fs: FrameSequence) void {
        // NOTE: not sure yet how intertwined Frequency will be with sweep/duty
        //  compared to in other channels, so leaving this unabstracted for now
        self.PeriodTimer -|= 1;
        if (self.PeriodTimer == 0) {
            self.Phase +%= 1;
            self.reset_frequency_timer();
        }

        self.Length.tick(fs, &self.Enable);
        self.Envelope.tick(fs, &self.Volume);
        //if (self.SweepFunctionalityEnabled) self.Sweep.tick(fs);
    }

    fn trigger(self: *VoicePulse) void {
        // FIXME: check whether Enable should not be set if DAC is off, or if DAC
        //  is just an override and they don't care about each other
        self.Enable = true;
        self.reset_frequency_timer();
        self.Length.trigger();
        self.Envelope.trigger(&self.Volume);
        //self.Sweep.trigger();
    }

    pub fn sample(self: *VoicePulse) u8 {
        if (!self.Enable) return 0;

        // 15/255 is plenty loud, so just not bothering with remapping and handling
        // overflows and all that; possibly add volume at app-level if needed
        return self.Volume * DutyCycleLUT[self.DutyCycle][self.Phase];
    }

    fn reset_frequency_timer(self: *VoicePulse) void {
        self.PeriodTimer = 4 * (@as(usize, 2048) - self.Frequency);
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
            3 => self.Frequency = (self.Frequency & 0x700) | value,
            4 => {
                self.Frequency = (self.Frequency & 0xFF) | (@as(u11, value & 0b111) << 8);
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
pub const Length = struct {
    Timer: usize,
    Duration: u6,
    Enable: bool,

    pub const init = std.mem.zeroes(Length);

    pub fn tick(self: *Length, fs: FrameSequence, ch_enable: *bool) void {
        if (fs.L > 0 and self.Enable and self.Timer > 0) {
            self.Timer -= 1;
            if (self.Timer == 0) ch_enable.* = false;
        }
    }

    pub fn trigger(self: *Length) void {
        if (self.Timer == 0) self.set_timer(0);
    }

    pub fn update_length(self: *Length, duration: u6) void {
        self.Duration = duration;
        self.set_timer(duration);
    }

    pub fn set_timer(self: *Length, duration: u6) void {
        self.Timer = @as(usize, 64) - duration;
    }
};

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

// NOTE: clock notes may be wrong, but leaving here for reference on numbers
// clocked at 2^21Hz (2 t-cycles), sample rate can be anywhere from 2^21Hz to 1024Hz
pub const VoiceWave = packed struct(u40) {
    ___1: u7, // 0x00
    DACEnable: bool,
    LengthTimer: u8, // 0x01
    ___2: u5, // 0x02
    OutputLevel: u2, // 0=mute, 1=100%, 2=50%, 3=25%
    ___3: u1,
    Period: u11, // 0x03.0..0x04.2, FIXME: lies between byte boundary, make sure packed struct plays nice
    ___4: u3, // 0x04.3
    ControlEnable: bool,
    ControlTrigger: bool,
};

// NOTE: clock notes may be wrong, but leaving here for reference on numbers
// LFSR clocked at anywhere from 2^19Hz to ~4.5Hz, with 0Hz cases possible
pub const VoiceNoise = packed struct(u40) {
    ___1: u8, // 0x00
    LengthTimer: u6, // 0x01
    ___2: u2,
    VolumeSweepPace: u3, // 0x02
    VolumeEnvelopeDirection: u1,
    InitialVolume: u4,
    ClockDivider: u3, // 0x03
    LFSRWidth: u1,
    ClockShift: u4,
    ___3: u6, // 0x04
    ControlEnable: bool,
    ControlTrigger: bool,
};

pub const MasterControl = packed struct(u24) {
    VolumeRt: Volume,
    VolumeLf: Volume,
    PanningRt: ChannelEnable,
    PanningLf: ChannelEnable,
    GlobalEnable: ChannelEnable,
    ___1: u3,
    AudioEnable: bool,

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
        0xFF1A...0xFF1E => std.mem.asBytes(&self.VWv)[addr - 0xFF1A],
        0xFF1F...0xFF23 => std.mem.asBytes(&self.VNs)[addr - 0xFF1F],
        0xFF24...0xFF26 => std.mem.asBytes(&self.Control)[addr - 0xFF24],
        0xFF30...0xFF3F => self.WaveRAM[addr - 0xFF30],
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
        0xFF1A...0xFF1E => std.mem.asBytes(&self.VWv)[addr - 0xFF1A] = value,
        0xFF1F...0xFF23 => std.mem.asBytes(&self.VNs)[addr - 0xFF1F] = value,
        0xFF24...0xFF26 => std.mem.asBytes(&self.Control)[addr - 0xFF24] = value,
        0xFF30...0xFF3F => self.WaveRAM[addr - 0xFF30] = value,
        else => unreachable,
    }
}

//------------------------------------------------------------------------------

test {
    std.testing.refAllDecls(APU);
}
