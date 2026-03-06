//! GB Joypad interface implementation for the app
const Input = @This();

// TODO: input mapping
// TODO: debug feature integration
// TODO: SOCD cleaning opt

const std = @import("std");
const assert = std.debug.assert;
const panic = std.debug.panic;
const IntegerBitSet = std.bit_set.IntegerBitSet;

const c = @import("c.zig").c;
const SDLE = @import("c.zig").SDLE;
const SDLEP = @import("c.zig").SDLEP;
const SDLTryErrorPrint = @import("c.zig").SDLTryErrorPrint;

const Joypad = @import("gb_joypad.zig");
const Memory = @import("gb_memory.zig");

joypad: Joypad,

pad: u4,
btn: u4,
gamepad_pad: IntegerBitSet(4),
gamepad_btn: IntegerBitSet(4),
keyboard_pad: IntegerBitSet(4),
keyboard_btn: IntegerBitSet(4),

pub fn init(memory: *Memory) Input {
    return Input{
        .joypad = .init(memory, &JoypadVTable),
        .pad = 0,
        .btn = 0,
        .gamepad_pad = .initEmpty(),
        .gamepad_btn = .initEmpty(),
        .keyboard_pad = .initEmpty(),
        .keyboard_btn = .initEmpty(),
    };
}

pub fn set_key(self: *Input, comptime device: enum(u1) { keyboard, gamepad }, key: Joypad.Key, down: bool) void {
    const kind = key.kind();
    switch (kind) {
        .pad => {
            switch (device) {
                .gamepad => self.gamepad_pad.setValue(@intFromEnum(key) % 4, down),
                .keyboard => self.keyboard_pad.setValue(@intFromEnum(key) % 4, down),
            }
            const new_pad = self.gamepad_pad.mask | self.keyboard_pad.mask;
            defer self.pad = new_pad;
            if ((new_pad ^ self.pad) & new_pad & key.mask() > 0)
                self.joypad.report_button_down(key); // send irq
        },
        .btn => {
            switch (device) {
                .gamepad => self.gamepad_btn.setValue(@intFromEnum(key) % 4, down),
                .keyboard => self.keyboard_btn.setValue(@intFromEnum(key) % 4, down),
            }
            const new_btn = self.gamepad_btn.mask | self.keyboard_btn.mask;
            defer self.btn = new_btn;
            if ((new_btn ^ self.btn) & new_btn & key.mask() > 0)
                self.joypad.report_button_down(key); // send irq
        },
    }
}

pub fn handle_event(self: *Input, event: *c.SDL_Event) void {
    switch (event.type) {
        c.SDL_EVENT_KEY_DOWN,
        c.SDL_EVENT_KEY_UP,
        => self.handle_scancode(event.key.scancode, event.key.down),
        c.SDL_EVENT_GAMEPAD_BUTTON_DOWN,
        c.SDL_EVENT_GAMEPAD_BUTTON_UP,
        => self.handle_gamepad_button(event.gbutton.button, event.gbutton.down),
        c.SDL_EVENT_GAMEPAD_AXIS_MOTION => {}, // not using axises for now
        c.SDL_EVENT_GAMEPAD_ADDED => {
            const jid = event.gdevice.which;
            _ = c.SDL_OpenGamepad(jid) orelse return;
        },
        c.SDL_EVENT_GAMEPAD_REMOVED => {
            const jid = event.gdevice.which;
            const gamepad = c.SDL_OpenGamepad(jid) orelse return;
            c.SDL_CloseGamepad(gamepad);
        },
        else => panic("event not supported: {d}", .{event.type}),
    }
}

pub fn handle_scancode(self: *Input, code: c_uint, down: bool) void {
    switch (code) {
        c.SDL_SCANCODE_UP => self.set_key(.keyboard, .up, down),
        c.SDL_SCANCODE_DOWN => self.set_key(.keyboard, .dn, down),
        c.SDL_SCANCODE_LEFT => self.set_key(.keyboard, .lf, down),
        c.SDL_SCANCODE_RIGHT => self.set_key(.keyboard, .rt, down),
        c.SDL_SCANCODE_A => self.set_key(.keyboard, .a, down),
        c.SDL_SCANCODE_S => self.set_key(.keyboard, .b, down),
        c.SDL_SCANCODE_GRAVE => self.set_key(.keyboard, .se, down),
        c.SDL_SCANCODE_ESCAPE => self.set_key(.keyboard, .st, down),
        else => {},
    }
}

pub fn handle_gamepad_button(self: *Input, code: c_uint, down: bool) void {
    switch (code) {
        c.SDL_GAMEPAD_BUTTON_DPAD_UP => self.set_key(.gamepad, .up, down),
        c.SDL_GAMEPAD_BUTTON_DPAD_DOWN => self.set_key(.gamepad, .dn, down),
        c.SDL_GAMEPAD_BUTTON_DPAD_LEFT => self.set_key(.gamepad, .lf, down),
        c.SDL_GAMEPAD_BUTTON_DPAD_RIGHT => self.set_key(.gamepad, .rt, down),
        c.SDL_GAMEPAD_BUTTON_EAST => self.set_key(.gamepad, .a, down),
        c.SDL_GAMEPAD_BUTTON_SOUTH => self.set_key(.gamepad, .b, down),
        c.SDL_GAMEPAD_BUTTON_BACK => self.set_key(.gamepad, .se, down),
        c.SDL_GAMEPAD_BUTTON_START => self.set_key(.gamepad, .st, down),
        else => {},
    }
}

//------------------------------------------------------------------------------
// INTERFACE

const JoypadVTable = Joypad.VTable{
    .get_pad = joypad_get_pad,
    .get_btn = joypad_get_btn,
};

fn joypad_get_pad(pad: *Joypad) u4 {
    const self: *Input = @alignCast(@fieldParentPtr("joypad", pad));
    return self.pad;
}

fn joypad_get_btn(pad: *Joypad) u4 {
    const self: *Input = @alignCast(@fieldParentPtr("joypad", pad));
    return self.btn;
}
