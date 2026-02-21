const Processor = @This();

const std = @import("std");
const assert = std.debug.assert;
const panic = std.debug.panic;

const Instruction = @import("gb_instruction.zig");

// RAM
ROM: []u8,
WRAM: []u8,
VRAM: []u8,
BOOT: [0x100]u8,
IOREG: [0x100]u8, // IO, HRAM, IER

// register file
IR: u8,
IE: u8,
R: [8]u8, // B C D E H L F A; ordered specifically for instruction compatibility
PC: u16,
SP: u16,

ClockRate: u64, // 4194304
ClockCycle: u64, // t-cycles

//ALU1: u8,
//ALU2: u8,
//IDU: u16,

pub const start = std.mem.zeroes(Processor);

// TODO: verify bit order is correct
pub const Flags = packed struct(u8) { _: u4, C: bool, H: bool, N: bool, Z: bool };

inline fn BC(self: *Processor) *u16 {
    return @alignCast(std.mem.bytesAsValue(u16, self.R[0..1]));
}

inline fn BCw(self: *Processor, value: u16) void {
    self.BC().* = std.mem.nativeToBig(u16, value);
}

inline fn BCr(self: *Processor) u16 {
    return std.mem.bigToNative(u16, self.BC().*);
}

inline fn DE(self: *Processor) *u16 {
    return @alignCast(std.mem.bytesAsValue(u16, self.R[2..3]));
}

inline fn DEw(self: *Processor, value: u16) void {
    self.DE().* = std.mem.nativeToBig(u16, value);
}

inline fn DEr(self: *Processor) u16 {
    return std.mem.bigToNative(u16, self.DE().*);
}

inline fn HL(self: *Processor) *u16 {
    return @alignCast(std.mem.bytesAsValue(u16, self.R[4..5]));
}

inline fn HLw(self: *Processor, value: u16) void {
    self.HL().* = std.mem.nativeToBig(u16, value);
}

inline fn HLr(self: *Processor) u16 {
    return std.mem.bigToNative(u16, self.HL().*);
}

inline fn F(self: *Processor) *Flags {
    return @ptrCast(&self.R[6]);
}

pub fn inc_mcycle(self: *Processor) void {
    self.ClockCycle += 4;

    if (self.ClockCycle % 456 == 0) { // LY
        //std.log.debug("LY :: T{d:0>8} LY{d}", .{ self.ClockCycle, self.memory_map(0xFF44).* });
        self.memory_map(0xFF44).* = @truncate((self.ClockCycle / 456) % 154);
    }
}

pub inline fn inc_mcycle_n(self: *Processor, comptime n: usize) void {
    inline for (0..n) |_| self.inc_mcycle();
}

pub fn tick(self: *Processor) !void {
    if (self.ClockCycle % 4 != 0) return;
    defer self.inc_mcycle();

    const inst_data = self.memory_read(self.PC);
    const inst: Instruction = .decode(inst_data, self.IR);
    self.IR = inst_data;
    self.PC += 1;

    op: switch (inst.opcode) {
        .LD => {
            assert(inst.operand1.kind.bus_size() == inst.operand2.kind.bus_size());
            const value = self.operand_read(inst.operand2);
            self.operand_write(inst.operand1, value);
        },
        .CALL => {
            assert(inst.operand1.kind == .CC or inst.operand1.kind == .None);
            assert(inst.operand2.kind == .IMM16);
            defer self.SP -= 2;
            const addr = self.operand_read(inst.operand2);
            if (inst.operand1.kind == .None or !self.F().Z) {
                self.memory_write(self.SP - 1, @truncate(addr >> 8));
                self.memory_write(self.SP - 2, @truncate(addr));
                self.PC = addr;
            }
        },
        .RET => {
            assert(inst.operand1.kind == .CC or inst.operand1.kind == .None);
            if (inst.operand1.kind == .None or !self.F().Z) {
                defer self.SP += 2;
                const lsb = self.memory_read(self.SP + 0);
                const msb = self.memory_read(self.SP + 1);
                self.PC = (@as(u16, @intCast(msb)) << 8) | lsb;
            }
        },
        .JR => {
            assert(inst.operand1.kind == .CC or inst.operand1.kind == .None);
            assert(inst.operand2.kind == .IMM8);
            const offset: i8 = @bitCast(@as(u8, @truncate(self.operand_read(inst.operand2))));
            if (inst.operand1.kind == .None or !self.F().Z) {
                const pc = @as(i16, @bitCast(self.PC)) +% offset; // FIXME: confirm if overflow is correct
                self.PC = @bitCast(pc);
            }
        },
        .SUB => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always SUB A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const flags = self.F();
            const value = self.R[7] -% self.operand_read(inst.operand2);
            self.R[7] = @truncate(value);
            flags.Z = (value & 0xFF) == 0;
            flags.N = true;
            flags.H = (value & 0x08) > 0;
            flags.C = (value & 0x80) > 0;
        },
        .SBC => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always SBC A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const flags = self.F();
            const value = self.R[7] -% self.operand_read(inst.operand2) -% @intFromBool(flags.C);
            self.R[7] = @truncate(value);
            flags.Z = (value & 0xFF) == 0;
            flags.N = true;
            flags.H = (value & 0x08) > 0;
            flags.C = (value & 0x80) > 0;
        },
        .CP => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always CP A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const flags = self.F();
            const value = self.R[7] -% self.operand_read(inst.operand2);
            flags.Z = (value & 0xFF) == 0;
            flags.N = true;
            flags.H = (value & 0x08) > 0;
            flags.C = (value & 0x80) > 0;
        },
        .XOR => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always XOR A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const value = self.operand_read(inst.operand2);
            self.R[7] = self.R[7] ^ @as(u8, @truncate(value));
        },
        .PUSH => {
            assert(inst.operand1.kind == .RP2);
            defer self.SP -= 2;
            const value = self.operand_read(inst.operand1);
            self.memory_write(self.SP - 1, @truncate(value >> 8));
            self.memory_write(self.SP - 2, @truncate(value));
        },
        .POP => {
            assert(inst.operand1.kind == .RP2);
            defer self.SP += 2;
            const lsb = self.memory_read(self.SP + 0);
            const msb = self.memory_read(self.SP + 1);
            self.operand_write(inst.operand1, (@as(u16, @intCast(msb)) << 8) | lsb);
        },
        .INC => {
            assert(inst.operand1.kind == .R or inst.operand1.kind == .RP1);
            const value = self.operand_read(inst.operand1) +% 1; // FIXME: confirm if overflow is correct
            self.operand_write(inst.operand1, value);
            if (inst.operand1.kind == .R) {
                const flags = self.F();
                flags.Z = (value & 0xFF) == 0;
                flags.N = false;
                flags.H = (value & 0x08) > 0;
            }
        },
        .DEC => {
            assert(inst.operand1.kind == .R or inst.operand1.kind == .RP1);
            const value = self.operand_read(inst.operand1) -% 1; // FIXME: confirm if overflow is correct
            self.operand_write(inst.operand1, value);
            if (inst.operand1.kind == .R) {
                const flags = self.F();
                flags.Z = (value & 0xFF) == 0;
                flags.N = true;
                flags.H = (value & 0x08) > 0;
            }
        },
        .BIT => {
            assert(inst.operand1.kind == .Value);
            assert(inst.operand2.kind == .R);
            const value: u8 = @truncate(self.operand_read(inst.operand2));
            const mask = @as(u8, 1) << @as(u3, @truncate(inst.operand1.value));
            const flags = self.F();
            flags.Z = (value & mask) == 0;
            flags.N = false;
            flags.H = true;
        },
        .RES => {
            assert(inst.operand1.kind == .Value);
            assert(inst.operand2.kind == .R);
            const value: u8 = @truncate(self.operand_read(inst.operand2));
            const mask = @as(u8, 1) << @as(u3, @truncate(inst.operand1.value));
            self.operand_write(inst.operand2, value & ~mask);
        },
        .SET => {
            assert(inst.operand1.kind == .Value);
            assert(inst.operand2.kind == .R);
            const value: u8 = @truncate(self.operand_read(inst.operand2));
            const mask = @as(u8, 1) << @as(u3, @truncate(inst.operand1.value));
            self.operand_write(inst.operand2, value | mask);
        },
        .PREFIX => {},
        .NOP => {},
        .NOIMPL => panic("instruction not implemented\n{f}\n{f}\n", .{ inst, self }),
        else => continue :op .NOIMPL,
    }
}

pub inline fn memory_map(self: *Processor, addr: u16) *u8 {
    return switch (addr) {
        0x0000...0x00FF => if (self.IOREG[0x50] & 0x01 > 0) &self.ROM[addr] else &self.BOOT[addr],
        0x0100...0x3FFF => &self.ROM[addr],
        0x4000...0x7FFF => &self.ROM[addr], // TODO: MBC
        0x8000...0x9FFF => &self.VRAM[addr & 0x1FFF],
        //0xA000...0xBFFF => // external RAM (cartridge)
        0xC000...0xDFFF => &self.WRAM[addr & 0x1FFF],
        0xE000...0xFDFF => &self.WRAM[addr & 0x1FFF], // Echo RAM
        //0xFE00...0xFE9F => // object attribute memory
        //0xFEA0...0xFEFF => // "not usable" memory
        0xFF00...0xFFFF => &self.IOREG[addr & 0xFF], // IO, HRAM, IER
        else => panic("memory region mapping not implemented ({X:0>4})", .{addr}),
    };
}

pub fn memory_write(self: *Processor, addr: u16, value: u8) void {
    self.memory_map(addr).* = value;
}

pub fn memory_read(self: *Processor, addr: u16) u8 {
    return self.memory_map(addr).*;
}

pub fn operand_read(self: *Processor, op: Instruction.Operand) u16 {
    assert(op.kind.bus_size() > 0);
    assert(op.kind.bus_size() < 3);
    var value: u16 = 0;
    switch (op.kind.bus_size()) {
        1 => switch (op.kind) {
            .R => if (@as(Instruction.R, @enumFromInt(op.value)) == .HLi) {
                value = self.memory_read(self.HLr());
            } else {
                value = self.R[op.value];
            },
            .FF00i_R => {
                const r: u8 = @truncate(self.operand_read(.kv(.R, op.value)));
                const addr = @as(u16, 0xFF00) | r;
                value = self.memory_read(addr);
            },
            .FF00i_IMM8 => {
                const r: u8 = @truncate(self.operand_read(.k(.IMM8)));
                const addr = @as(u16, 0xFF00) | r;
                value = self.memory_read(addr);
            },
            .IMM8 => {
                defer self.PC += 1;
                value = self.memory_read(self.PC);
            },
            .RP3 => switch (@as(Instruction.RP3, @enumFromInt(op.value))) {
                .BCi => value = self.memory_read(self.BCr()),
                .DEi => value = self.memory_read(self.DEr()),
                .HLpi, .HLmi => |v| {
                    const hl = self.HLr();
                    value = self.memory_read(hl);
                    self.HLw(if (v == .HLpi) hl +% 1 else hl -% 1);
                },
            },
            else => unreachable,
        },
        2 => switch (op.kind) {
            .IMM16 => {
                defer self.PC += 2;
                value = self.memory_read(self.PC + 1);
                value = (value << 8) | self.memory_read(self.PC);
            },
            .RP1 => switch (@as(Instruction.RP1, @enumFromInt(op.value))) {
                .BC => value = self.BCr(),
                .DE => value = self.DEr(),
                .HL => value = self.HLr(),
                .SP => value = self.SP,
            },
            .RP2 => switch (@as(Instruction.RP2, @enumFromInt(op.value))) {
                .BC => value = self.BCr(),
                .DE => value = self.DEr(),
                .HL => value = self.HLr(),
                .AF => value = (@as(u16, @intCast(self.R[7])) << 8) | self.R[6],
            },
            .IMM16i, .RP1_IMM8 => panic("operand reader not implemented: {f}", .{op}),
            else => unreachable,
        },
        else => unreachable,
    }
    return value;
}

pub fn operand_write(self: *Processor, op: Instruction.Operand, value: u16) void {
    assert(op.kind.bus_size() > 0);
    assert(op.kind.bus_size() < 3);
    switch (op.kind.bus_size()) {
        1 => switch (op.kind) {
            .R => if (@as(Instruction.R, @enumFromInt(op.value)) == .HLi) {
                self.memory_write(self.HLr(), @truncate(value));
            } else {
                self.R[op.value] = @truncate(value);
            },
            .FF00i_R => {
                const r: u8 = @truncate(self.operand_read(.kv(.R, op.value)));
                const addr = @as(u16, 0xFF00) | r;
                self.memory_write(addr, @truncate(value));
            },
            .FF00i_IMM8 => {
                const r: u8 = @truncate(self.operand_read(.k(.IMM8)));
                const addr = @as(u16, 0xFF00) | r;
                self.memory_write(addr, @truncate(value));
            },
            .RP3 => switch (@as(Instruction.RP3, @enumFromInt(op.value))) {
                .BCi => self.memory_write(self.BCr(), @truncate(value)),
                .DEi => self.memory_write(self.DEr(), @truncate(value)),
                .HLpi, .HLmi => |v| {
                    const hl = self.HLr();
                    self.memory_write(hl, @truncate(value));
                    self.HLw(if (v == .HLpi) hl +% 1 else hl -% 1);
                },
            },
            .IMM8 => panic("operand writer not implemented: {f}", .{op}),
            else => unreachable,
        },
        2 => switch (op.kind) {
            .RP1 => switch (@as(Instruction.RP1, @enumFromInt(op.value))) {
                .BC => self.BCw(value),
                .DE => self.DEw(value),
                .HL => self.HLw(value),
                .SP => self.SP = value,
            },
            .RP2 => switch (@as(Instruction.RP2, @enumFromInt(op.value))) {
                .BC => self.BCw(value),
                .DE => self.DEw(value),
                .HL => self.HLw(value),
                .AF => {
                    self.R[7] = @truncate(value >> 8); // A
                    self.R[6] = @truncate(value); // F
                },
            },
            .IMM16, .IMM16i, .RP1_IMM8 => panic("operand writer not implemented: {f}", .{op}),
            else => unreachable,
        },
        else => unreachable,
    }
}

pub fn format(self: Processor, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.print("CPU(", .{});
    try writer.print(
        "IR:{X:0>2} IE:{X:0>2} PC:{X:0>4} SP:{X:0>4}",
        .{ self.IR, self.IE, self.PC, self.SP },
    );
    try writer.print(
        " B:{X:0>2} C:{X:0>2} D:{X:0>2} E:{X:0>2} H:{X:0>2} L:{X:0>2} F:{X:0>2} A:{X:0>2}",
        .{ self.R[0], self.R[1], self.R[2], self.R[3], self.R[4], self.R[5], self.R[6], self.R[7] },
    );
    try writer.print(")", .{});
}
