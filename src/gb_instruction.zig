/// instruction configuration for execute stage, which will generate the actual
/// microcode commands
const Instruction = @This();

const std = @import("std");
const panic = std.debug.panic;

opcode: Opcode,
operand1: Operand,
operand2: Operand,

// zig fmt: off
pub const Opcode = enum(u8) { 
    RLC, RRC, RL, RR, SLA, SRA, SWAP, SRL, 
    RLCA, RRCA, RLA, RRA, DAA, CPL, SCF, CCF, BIT, RES, SET, 
    ADD, ADD_R16, ADD_R16e, ADC, SUB, SBC, AND, XOR, OR, CP, INC, DEC, 
    NOP, STOP, HALT, PREFIX, DI, EI, 
    CALL, JP, JR, RET, RETI, RST, 
    LD, PUSH, POP, 
    NOIMPL, // non-opcode fallback for internal error signaling
};
// zig fmt: on
const ALUMap = [8]Opcode{ .ADD, .ADC, .SUB, .SBC, .AND, .XOR, .OR, .CP };
const ROTMap = [8]Opcode{ .RLC, .RRC, .RL, .RR, .SLA, .SRA, .SWAP, .SRL };
const ACCFLGMap = [8]Opcode{ .RLCA, .RRCA, .RLA, .RRA, .DAA, .CPL, .SCF, .CCF };

// NOTE: `i` suffix in enum members means "indirect"
pub const R = enum(u3) { B, C, D, E, H, L, HLi, A };
pub const RP1 = enum(u2) { BC, DE, HL, SP };
pub const RP2 = enum(u2) { BC, DE, HL, AF };
pub const RP3 = enum(u2) { BCi, DEi, HLpi, HLmi };
pub const CC = enum(u2) { NZ, Z, NC, C }; // PO, PE, P, M not supported on gameboy

pub const Operand = packed struct(u8) {
    kind: Kind,
    value: u4,

    pub const Kind = enum(u4) {
        // zig fmt: off
        None, Value, R, RP1, RP2, RP3, CC, IMM8, IMM16, IMM16i, IMM16i2, // standard
        FF00i_IMM8, FF00i_R, RP1_IMM8, // special cases
        // zig fmt: on

        pub fn bus_size(kind: Kind) u2 {
            return switch (kind) {
                .None, .Value, .CC => 0,
                .R, .RP3, .IMM8, .IMM16i => 1,
                .RP1, .RP2, .IMM16, .IMM16i2 => 2,
                .FF00i_IMM8, .FF00i_R => 1,
                .RP1_IMM8 => 2,
            };
        }
    };

    pub const none = Operand{ .kind = .None, .value = 0 };

    pub inline fn k(kind: Kind) Operand {
        return .{ .kind = kind, .value = 0 };
    }

    pub inline fn kv(kind: Kind, value: u4) Operand {
        return .{ .kind = kind, .value = value };
    }

    pub fn format(self: Operand, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("{t}", .{self.kind});
        switch (self.kind) {
            .None, .IMM8, .IMM16, .IMM16i, .IMM16i2, .FF00i_IMM8 => {},
            .Value => try writer.print("({d})", .{self.value}),
            .R, .FF00i_R => try writer.print("({t})", .{@as(R, @enumFromInt(self.value))}),
            .RP1, .RP1_IMM8 => try writer.print("({t})", .{@as(RP1, @enumFromInt(self.value))}),
            .RP2 => try writer.print("({t})", .{@as(RP2, @enumFromInt(self.value))}),
            .RP3 => try writer.print("({t})", .{@as(RP3, @enumFromInt(self.value))}),
            .CC => try writer.print("({t})", .{@as(CC, @enumFromInt(self.value))}),
        }
    }
};

inline fn zero(opcode: Opcode) Instruction {
    return .{ .opcode = opcode, .operand1 = .none, .operand2 = .none };
}

inline fn one(opcode: Opcode, op1: Operand) Instruction {
    return .{ .opcode = opcode, .operand1 = op1, .operand2 = .none };
}

inline fn two(opcode: Opcode, op1: Operand, op2: Operand) Instruction {
    return .{ .opcode = opcode, .operand1 = op1, .operand2 = op2 };
}

// NOTE: this could probably be modeled after the GB more directly by translating
//  the decoding hardware stages into bit ops, see gekkio tweets/website:
//  https://gekkio.fi/blog/2022/8-years-of-game-boy-tweets/
pub fn decode(data: u8, prefix_latched: bool) Instruction {
    const XYZ = @as(packed struct(u8) { z: u3, y: u3, x: u2 }, @bitCast(data));
    const XPQZ = @as(packed struct(u8) { z: u3, q: u1, p: u2, x: u2 }, @bitCast(data));

    if (prefix_latched) return switch (XYZ.x) {
        0 => .one(ROTMap[XYZ.y], .kv(.R, XYZ.z)),
        1 => .two(.BIT, .kv(.Value, XYZ.y), .kv(.R, XYZ.z)),
        2 => .two(.RES, .kv(.Value, XYZ.y), .kv(.R, XYZ.z)),
        3 => .two(.SET, .kv(.Value, XYZ.y), .kv(.R, XYZ.z)),
    };

    return switch (XYZ.x) {
        0 => switch (XYZ.z) {
            0 => switch (XYZ.y) {
                0 => .zero(.NOP),
                1 => .two(.LD, .k(.IMM16i2), .kv(.RP1, @intFromEnum(RP1.SP))),
                2 => .zero(.STOP),
                3 => .two(.JR, .none, .k(.IMM8)),
                4...7 => .two(.JR, .kv(.CC, XYZ.y - 4), .k(.IMM8)),
            },
            1 => switch (XPQZ.q) {
                0 => .two(.LD, .kv(.RP1, XPQZ.p), .k(.IMM16)),
                1 => .two(.ADD_R16, .kv(.RP1, @intFromEnum(RP1.HL)), .kv(.RP1, XPQZ.p)),
            },
            2 => switch (XPQZ.q) {
                0 => .two(.LD, .kv(.RP3, XPQZ.p), .kv(.R, @intFromEnum(R.A))),
                1 => .two(.LD, .kv(.R, @intFromEnum(R.A)), .kv(.RP3, XPQZ.p)),
            },
            3 => switch (XPQZ.q) {
                0 => .one(.INC, .kv(.RP1, XPQZ.p)),
                1 => .one(.DEC, .kv(.RP1, XPQZ.p)),
            },
            4 => .one(.INC, .kv(.R, XYZ.y)),
            5 => .one(.DEC, .kv(.R, XYZ.y)),
            6 => .two(.LD, .kv(.R, XYZ.y), .k(.IMM8)),
            7 => .zero(ACCFLGMap[XYZ.y]),
        },
        1 => if (data == 0x76) .zero(.HALT) else .two(.LD, .kv(.R, XYZ.y), .kv(.R, XYZ.z)),
        2 => .two(ALUMap[XYZ.y], .kv(.R, @intFromEnum(R.A)), .kv(.R, XYZ.z)),
        3 => switch (XYZ.z) {
            0 => switch (XYZ.y) {
                0...3 => .one(.RET, .kv(.CC, XYZ.y)),
                4 => .two(.LD, .k(.FF00i_IMM8), .kv(.R, @intFromEnum(R.A))),
                5 => .two(.ADD_R16e, .kv(.RP1, @intFromEnum(RP1.SP)), .k(.IMM8)),
                6 => .two(.LD, .kv(.R, @intFromEnum(R.A)), .k(.FF00i_IMM8)),
                //7 => .two(.ADD_R16e, .kv(.RP1, @intFromEnum(RP1.HL)), .k(.IMM8)),
                else => panic("opcode not implemented: {X:0>2}", .{data}), // FIXME: impl
            },
            1 => switch (XPQZ.q) {
                0 => .one(.POP, .kv(.RP2, XPQZ.p)),
                1 => switch (XPQZ.p) {
                    0 => .zero(.RET),
                    1 => .one(.RETI, .kv(.RP2, XPQZ.p)),
                    2 => .two(.JP, .none, .kv(.RP1, @intFromEnum(RP1.HL))),
                    3 => .two(.LD, .kv(.RP1, @intFromEnum(RP1.SP)), .kv(.RP1, @intFromEnum(RP1.HL))),
                },
            },
            2 => switch (XYZ.y) {
                0...3 => .two(.JP, .kv(.CC, XYZ.y), .k(.IMM16)),
                4...7 => ins: {
                    const op_mem: Operand = if (XPQZ.q == 0) .kv(.FF00i_R, @intFromEnum(R.C)) else .k(.IMM16i);
                    break :ins switch (XYZ.y) {
                        4, 5 => .two(.LD, op_mem, .kv(.R, @intFromEnum(R.A))),
                        6, 7 => .two(.LD, .kv(.R, @intFromEnum(R.A)), op_mem),
                        else => unreachable,
                    };
                },
            },
            3 => switch (XYZ.y) {
                0 => .two(.JP, .none, .k(.IMM16)),
                1 => .zero(.PREFIX), // 0xCB
                6 => .zero(.DI),
                7 => .zero(.EI),
                else => panic("invalid opcode: {X:0>2}", .{data}),
            },
            4 => switch (XYZ.y) {
                0...3 => .two(.CALL, .kv(.CC, XYZ.y), .k(.IMM16)),
                else => panic("invalid opcode: {X:0>2}", .{data}),
            },
            5 => switch (XPQZ.q) {
                0 => .one(.PUSH, .kv(.RP2, XPQZ.p)),
                1 => switch (XPQZ.p) {
                    0 => .two(.CALL, .none, .k(.IMM16)),
                    else => panic("invalid opcode: {X:0>2}", .{data}),
                },
            },
            6 => .two(ALUMap[XYZ.y], .kv(.R, @intFromEnum(R.A)), .k(.IMM8)),
            7 => .one(.RST, .kv(.Value, XYZ.y)),
        },
    };
}

pub fn format(self: Instruction, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.print("Instruction :: {t: <4} {f}, {f}", .{ self.opcode, self.operand1, self.operand2 });
}

test {
    std.log.info("{f}", .{Instruction.decode(0x80, false)}); // ADD A, B
    std.log.info("{f}", .{Instruction.decode(0x14, true)}); // RL H
}
