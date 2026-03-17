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

const Addr = @import("gb_addr.zig");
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

// FIXME: seems to not ever send interrupt requests?
pub fn report_button_down(self: *Joypad, key: Key) void {
    const kind = key.kind();
    if (kind == .pad and !self.select_pad) return;
    if (kind == .btn and !self.select_btn) return;

    var keys: u4 = 0xF;
    if (self.select_btn) keys &= self.vtbl.get_btn(self);
    if (self.select_pad) keys &= self.vtbl.get_pad(self);
    // we can trust the button of the requested kind will be down, but if both
    // kinds are selected then we need the "off-kind" one to be up, else the
    // button is considered "already down" and no interrupt is sent
    if ((@as(u4, 1) << @as(u2, @truncate(@intFromEnum(key)))) & keys == 0) self.mem.send_irq_joypad();
}

pub const Kind = enum(u1) { pad = 0, btn = 1 };

pub const Key = enum(u3) {
    rt = 0,
    lf = 1,
    up = 2,
    dn = 3,
    a = 4,
    b = 5,
    se = 6,
    st = 7,

    pub fn kind(self: Key) Kind {
        return @enumFromInt(@as(u1, @truncate((@intFromEnum(self) & 0b100) >> 2)));
    }

    pub fn mask(self: Key) u4 {
        return @as(u4, 1) << @as(u2, @truncate(@intFromEnum(self)));
    }
};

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
        return std.mem.zeroInit(IOByte, .{ .Keys = ~keys, .SelectPad = !p, .SelectBtn = !b });
    }
};

//------------------------------------------------------------------------------
// MEMORY BUS

pub const BusVtbl: BusIOVTable = .{
    .read = bus_read,
    .write = bus_write,
};

fn bus_read(b: *BusIO, addr: u16) u8 {
    assert(addr == Addr.JOYP);
    const self: *Joypad = @alignCast(@fieldParentPtr("bus", b));
    var keys: u4 = 0;
    if (self.select_btn) keys |= self.vtbl.get_btn(self);
    if (self.select_pad) keys |= self.vtbl.get_pad(self);
    return @bitCast(IOByte.init(keys, self.select_pad, self.select_btn));
}

fn bus_write(b: *BusIO, addr: u16, value: u8) void {
    assert(addr == Addr.JOYP);
    const self: *Joypad = @alignCast(@fieldParentPtr("bus", b));
    const byte: IOByte = @bitCast(value);
    self.select_pad = !byte.SelectPad;
    self.select_btn = !byte.SelectBtn;
}
