//! GB Joypad interface implementation for the app
const Input = @This();

// TODO: input mapping
// TODO: controller input
// TODO: debug feature integration
// TODO: SOCD cleaning opt

const std = @import("std");
const assert = std.debug.assert;
const panic = std.debug.panic;
const IntegerBitSet = std.bit_set.IntegerBitSet;

const c = @import("c.zig").c;
const Joypad = @import("gb_joypad.zig");
const Memory = @import("gb_memory.zig");

joypad: Joypad,

pad: IntegerBitSet(4),
btn: IntegerBitSet(4),

pub fn init(memory: *Memory) Input {
    return Input{
        .joypad = .init(memory, &JoypadVTable),
        .pad = .initEmpty(),
        .btn = .initEmpty(),
    };
}

pub fn handle_scancode(self: *Input, code: c_uint, down: bool) void {
    switch (code) {
        c.SDL_SCANCODE_UP => self.set_joypad_key(.up, down),
        c.SDL_SCANCODE_DOWN => self.set_joypad_key(.dn, down),
        c.SDL_SCANCODE_LEFT => self.set_joypad_key(.lf, down),
        c.SDL_SCANCODE_RIGHT => self.set_joypad_key(.rt, down),
        c.SDL_SCANCODE_A => self.set_joypad_key(.a, down),
        c.SDL_SCANCODE_S => self.set_joypad_key(.b, down),
        c.SDL_SCANCODE_GRAVE => self.set_joypad_key(.se, down),
        c.SDL_SCANCODE_ESCAPE => self.set_joypad_key(.st, down),
        else => {},
    }
}

pub fn set_joypad_key(self: *Input, key: Joypad.Key, down: bool) void {
    const kind: Joypad.Kind = .from_key(key);
    switch (kind) {
        .btn => self.btn.setValue(@intFromEnum(key) % 4, down),
        .pad => self.pad.setValue(@intFromEnum(key) % 4, down),
    }

    if (down) self.joypad.report_button_down(key); // send interrupt
}

//------------------------------------------------------------------------------
// INTERFACE

const JoypadVTable = Joypad.VTable{
    .get_pad = joypad_get_pad,
    .get_btn = joypad_get_btn,
};

fn joypad_get_pad(pad: *Joypad) u4 {
    const self: *Input = @alignCast(@fieldParentPtr("joypad", pad));
    return self.pad.mask;
}

fn joypad_get_btn(pad: *Joypad) u4 {
    const self: *Input = @alignCast(@fieldParentPtr("joypad", pad));
    return self.btn.mask;
}
