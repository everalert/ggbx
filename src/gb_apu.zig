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

pub fn init(vtbl: *const VTable, mem: *Memory) APU {
    return APU{
        .vtbl = vtbl,
        .bus = .{ .vtbl = &BusVtbl },
        .mem = mem,
        .IsFirstAudioFrameTick = true,
        .IsFirstAudioFrameDIV = true,
        .Timer = 0,
        .Control = @bitCast(@as(u24, 0)),
        .VP1 = @bitCast(@as(u40, 0)),
        .VP2 = @bitCast(@as(u40, 0)),
        .VWv = @bitCast(@as(u40, 0)),
        .VNs = @bitCast(@as(u40, 0)),
        .WaveRAM = std.mem.zeroes([0x10]u8),
    };
}

// TODO: impl
pub fn tick(self: *APU) void {
    const div = self.mem.read(0xFF04);
    self.IsFirstAudioFrameTick = false;
    self.IsFirstAudioFrameDIV &= div % 2 == 0;

    // 512Hz; TODO: should be 6 bits in double-speed mode (CGB)
    if (self.IsFirstAudioFrameDIV or
        self.mem.read(0xFF04) & 0b11111 != 0)
        return;

    //std.log.debug("APU.tick  GOT PAST TIMING CHECK!!!", .{});
    self.Timer +%= 1;
    self.IsFirstAudioFrameTick = true; // TODO: figure out good duration; for now, once every 8192 t-cycles
    self.IsFirstAudioFrameDIV = true;

    //if (self.Timer % 2 == 0) _ = 0; // TODO: sound length tick
    //if (self.Timer % 4 == 2) _ = 0; // TODO: ch1 freq sweep tick
    //if (self.Timer == 7) _ = 0; // TODO: envelope sweep tick
}

// TODO: interface for output implementers
pub const VTable = struct {
    pub const NullVTable = VTable{};
};

// NOTE: clock notes may be wrong, but leaving here for reference on numbers
// clocked at 2^20Hz (1 m-cycle), samples rate can be anywhere from 2^20Hz to 512Hz
pub const VoicePulse = packed struct(u40) {
    SweepStep: u3, // 0x00
    SweepDirection: u1,
    SweepPace: u3,
    _reserved1: u1,
    LengthTimer: u6, // 0x01
    DutyCycle: u2, // 0=12.5%, 1=25%, 2=50%, 3=75%
    VolumeSweepPace: u3, // 0x02
    VolumeEnvelopeDirection: u1,
    InitialVolume: u4,
    Period: u11, // 0x03.0..0x04.2, FIXME: lies between byte boundary, make sure packed struct plays nice
    _reserved2: u3, // 0x04.3
    ControlLengthEnable: bool,
    ControlTrigger: bool,
};

// NOTE: clock notes may be wrong, but leaving here for reference on numbers
// clocked at 2^21Hz (2 t-cycles), sample rate can be anywhere from 2^21Hz to 1024Hz
pub const VoiceWave = packed struct(u40) {
    _reserved1: u7, // 0x00
    DACEnable: bool,
    LengthTimer: u8, // 0x01
    _reserved2: u5, // 0x02
    OutputLevel: u2, // 0=mute, 1=100%, 2=50%, 3=25%
    _reserved3: u1,
    Period: u11, // 0x03.0..0x04.2, FIXME: lies between byte boundary, make sure packed struct plays nice
    _reserved4: u3, // 0x04.3
    ControlLengthEnable: bool,
    ControlTrigger: bool,
};

// NOTE: clock notes may be wrong, but leaving here for reference on numbers
// LFSR clocked at anywhere from 2^19Hz to ~4.5Hz, with 0Hz cases possible
pub const VoiceNoise = packed struct(u40) {
    _reserved1: u8, // 0x00
    LengthTimer: u6, // 0x01
    _reserved2: u2,
    VolumeSweepPace: u3, // 0x02
    VolumeEnvelopeDirection: u1,
    InitialVolume: u4,
    ClockDivider: u3, // 0x03
    LFSRWidth: u1,
    ClockShift: u4,
    _reserved3: u6, // 0x04
    ControlLengthEnable: bool,
    ControlTrigger: bool,
};

pub const MasterControl = packed struct(u24) {
    VolumeRt: Volume,
    VolumeLf: Volume,
    PanningRt: ChannelEnable,
    PanningLf: ChannelEnable,
    GlobalEnable: ChannelEnable,
    _: u3,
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
        0xFF10...0xFF14 => std.mem.asBytes(&self.VP1)[addr - 0xFF10],
        0xFF15...0xFF19 => std.mem.asBytes(&self.VP2)[addr - 0xFF15],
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
        0xFF10...0xFF14 => std.mem.asBytes(&self.VP1)[addr - 0xFF10] = value,
        0xFF15...0xFF19 => std.mem.asBytes(&self.VP2)[addr - 0xFF15] = value,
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
