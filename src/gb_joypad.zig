//! interface for mem-mapped JOYP (0xFF00)
//!
//! notes for implementers:
//! - API manages game boy interaction entirely. the implementer only needs to
//!   provide the actual input values.
//! - API expects button-down bits to be high, in line with modern convention. the
//!   conversion to low bits as expected by the game boy is handled internally.
//! - when a button-down occurs, `report_button_down` should be called so that
//!   the input is forwarded to the core as an interrupt.
const Joypad = @This();

// NOTE: may be worth considering a separate model, where `tick` is part of the
//  vtable, and the implementer just reports the whole 8-bit state, while we just
//  figure out the rest from here. main drawback to this would be that we are
//  essentially processing input 4mil times a second that way

const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;
const IntegerBitSet = std.bit_set.IntegerBitSet;

const Memory = @import("gb_memory.zig");
const BusIO = Memory.BusIO;
const BusIOVTable = Memory.BusIO.BusIOVTable;

vtbl: *const VTable,
bus: BusIO,
mem: *Memory,

select_pad: bool,
select_btn: bool,

pub fn init(mem: *Memory, vtbl: *const VTable) Joypad {
    return Joypad{
        .vtbl = vtbl,
        .bus = .{ .vtbl = &BusVtbl },
        .mem = mem,
        .select_pad = false,
        .select_btn = false,
    };
}

pub fn report_button_down(self: *Joypad, key: Key) void {
    const kind: Kind = @bitCast(@as(u1, @truncate((@intFromEnum(key) & 0b100) >> 2)));
    if (kind == .pad and !self.select_pad) return;
    if (kind == .btn and !self.select_btn) return;

    var keys: u4 = 0xF;
    if (self.select_btn) keys &= self.vtbl.get_btn(self);
    if (self.select_pad) keys &= self.vtbl.get_pad(self);
    // we can trust the button of the requested kind will be down, but if both
    // kinds are selected then we need the "off-kind" one to be up, else the
    // button is considered "already down" and no interrupt is sent
    if ((@as(u4, 1) << (@intFromEnum(key) & 0b011)) & keys == 0) self.mem.send_irq_joypad();
}

pub const Kind = enum(u1) { pad = 0, btn = 1 };

pub const Key = enum(u3) { Rt = 0, Lf = 1, Up = 2, Dn = 3, A = 4, B = 5, Se = 6, St = 7 };

pub const VTable = struct {
    get_pad: *const fn (joy: *Joypad) u4,
    get_btn: *const fn (joy: *Joypad) u4,

    pub const NullVTable: VTable = .{ .get_pad = null_get_keys, .get_btn = null_get_keys };

    pub fn null_get_keys(_: *Joypad) u4 {
        return 0;
    }
};

pub const IOByte = packed struct(u8) {
    Keys: u4,
    SelectPad: bool,
    SelectBtn: bool,
    _: u2,

    pub fn init(keys: u4, p: bool, b: bool) IOByte {
        return std.mem.zeroInit(IOByte, .{ .Keys = ~keys, .SelectPad = p, .SelectBtn = b });
    }
};

//------------------------------------------------------------------------------
// MEMORY BUS

pub const BusVtbl: BusIOVTable = .{
    .read = bus_read,
    .write = bus_write,
};

fn bus_read(b: *BusIO, addr: u16) u8 {
    assert(addr == 0xFF00);
    const self: *Joypad = @alignCast(@fieldParentPtr("bus", b));
    var keys: u4 = 0;
    if (self.select_btn) keys |= self.vtbl.get_btn(self);
    if (self.select_pad) keys |= self.vtbl.get_pad(self);
    return @bitCast(IOByte.init(keys, self.select_pad, self.select_btn));
}

fn bus_write(b: *BusIO, addr: u16, value: u8) void {
    assert(addr == 0xFF00);
    const self: *Joypad = @alignCast(@fieldParentPtr("bus", b));
    const byte: IOByte = @bitCast(value);
    self.select_pad = byte.SelectPad;
    self.select_btn = byte.SelectBtn;
}
