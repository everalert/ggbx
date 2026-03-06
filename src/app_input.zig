//! GB Joypad interface implementation for the app
const Input = @This();

// TODO: input mapping
// TODO: controller input
// TODO: debug feature integration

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
        c.SDL_SCANCODE_UP => self.pad.setValue(@intFromEnum(Joypad.Key.Up) % 4, down),
        c.SDL_SCANCODE_DOWN => self.pad.setValue(@intFromEnum(Joypad.Key.Dn) % 4, down),
        c.SDL_SCANCODE_LEFT => self.pad.setValue(@intFromEnum(Joypad.Key.Lf) % 4, down),
        c.SDL_SCANCODE_RIGHT => self.pad.setValue(@intFromEnum(Joypad.Key.Rt) % 4, down),
        c.SDL_SCANCODE_A => self.btn.setValue(@intFromEnum(Joypad.Key.A) % 4, down),
        c.SDL_SCANCODE_S => self.btn.setValue(@intFromEnum(Joypad.Key.B) % 4, down),
        c.SDL_SCANCODE_GRAVE => self.btn.setValue(@intFromEnum(Joypad.Key.Se) % 4, down), // tilde
        c.SDL_SCANCODE_ESCAPE => self.btn.setValue(@intFromEnum(Joypad.Key.St) % 4, down),
        else => {},
    }

    // send interrupts
    if (down) switch (code) {
        c.SDL_SCANCODE_UP => self.joypad.report_button_down(.Up),
        c.SDL_SCANCODE_DOWN => self.joypad.report_button_down(.Dn),
        c.SDL_SCANCODE_LEFT => self.joypad.report_button_down(.Lf),
        c.SDL_SCANCODE_RIGHT => self.joypad.report_button_down(.Rt),
        c.SDL_SCANCODE_A => self.joypad.report_button_down(.A),
        c.SDL_SCANCODE_S => self.joypad.report_button_down(.B),
        c.SDL_SCANCODE_GRAVE => self.joypad.report_button_down(.Se),
        c.SDL_SCANCODE_ESCAPE => self.joypad.report_button_down(.St),
        else => {},
    };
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
