const Processor = @This();

const std = @import("std");
const assert = std.debug.assert;
const panic = std.debug.panic;

const Addr = @import("gb_addr.zig");
const Instruction = @import("gb_instruction.zig");
const Memory = @import("gb_memory.zig");

memory: *Memory,
mcycle_queue: usize, // FIXME: remove this, do timing entirely through bus emu

// register file
IR: u8,
IE: u8,
R: [8]u8, // B C D E H L F A; ordered specifically for instruction compatibility
PC: u16,
SP: u16,

IME: bool,
IMEQueued: bool,
PrefixLatched: bool,
Halted: bool,
Stopped: bool,

ClockRate: u64, // 4194304
ClockCycle: u64, // t-cycles

pub fn init(memory: *Memory) Processor {
    return std.mem.zeroInit(Processor, .{ .memory = memory });
}

fn interrupt_handle(self: *Processor) void {
    const int_flag = self.memory.read(Addr.IF) & 0x1F;
    const possible_interrupts = int_flag & self.IE;
    if (self.PrefixLatched or !self.IME or possible_interrupts == 0) return;

    const interrupt: u3 = @truncate(@ctz(possible_interrupts)); // interrupt priority is in lsb order
    self.memory.write(Addr.IF, int_flag & ~(@as(u8, 1) << interrupt)); // unset IF for interrupt
    self.write_sp(@truncate(self.PC >> 8)); // PUSH PC
    self.write_sp(@truncate(self.PC));
    self.PC = 0x40 + @as(u16, 8) * interrupt; // CALL interrupt

    self.mcycle_queue += 5; // 2 NOPs + 2 SP writes + PC write
    self.Halted = false;
    self.IME = false;
}

// t-cycle tick
pub fn tick(self: *Processor) !void {
    // TODO: move to bus, probably? (since it controls ticking of everything)
    if (self.Stopped) {
        if (self.memory.read(Addr.JOYP) & 0x0F == 0b1111) return; // only cancels on input
        self.Stopped = false;
    }

    // TODO: call cpu tick from bus/memory instead
    self.memory.tick();

    self.ClockCycle += 1;
    if (self.ClockCycle % 4 == 0) self.mcycle_queue -|= 1;
    if (self.ClockCycle % 4 != 0 or self.mcycle_queue > 0) return;

    self.interrupt_handle();
    if (self.Halted) return;

    // FIXME: check if this should run during HALT (i.e. before above return)
    defer if (self.IMEQueued) {
        self.IMEQueued = false;
        self.IME = true;
    };

    const inst_data = self.read_pc();
    const inst: Instruction = .decode(inst_data, self.PrefixLatched);
    self.PrefixLatched = inst.opcode == .PREFIX;
    self.IR = inst_data;

    switch (inst.opcode) {
        .LD => {
            assert(inst.operand1.kind.bus_size() == inst.operand2.kind.bus_size());
            const value = self.operand_read(inst.operand2);
            self.operand_write(inst.operand1, value);
            if (inst.operand2.kind == .RP1_IMM8) {
                const value_p = self.operand_read(.kv(.RP1, inst.operand2.value));
                const flags = self.F();
                flags.Z = false;
                flags.N = false;
                flags.H = (value & 0xF) < (value_p & 0xF);
                flags.C = (value & 0xFF) < (value_p & 0xFF);
            }
        },
        .CALL => {
            assert(inst.operand1.kind == .CC or inst.operand1.kind == .None);
            assert(inst.operand2.kind == .IMM16);
            const addr = self.operand_read(inst.operand2);
            if (inst.operand1.kind == .None or self.F().cond(@enumFromInt(inst.operand1.value))) {
                self.write_sp(@truncate(self.PC >> 8));
                self.write_sp(@truncate(self.PC));
                self.mcycle_queue += 1;
                self.PC = addr;
            }
        },
        .RET => {
            assert(inst.operand1.kind == .CC or inst.operand1.kind == .None);
            self.mcycle_queue += 1;
            if (inst.operand1.kind == .None or self.F().cond(@enumFromInt(inst.operand1.value))) {
                const lsb = self.read_sp();
                const msb = self.read_sp();
                self.mcycle_queue += 1;
                self.PC = (@as(u16, @intCast(msb)) << 8) | lsb;
            }
        },
        .RST => {
            assert(inst.operand1.kind == .Value);
            const value = @as(u8, inst.operand1.value) * 8;
            self.write_sp(@truncate(self.PC >> 8));
            self.write_sp(@truncate(self.PC));
            self.mcycle_queue += 1;
            self.PC = value;
        },
        .JP => {
            assert(inst.operand1.kind == .CC or inst.operand1.kind == .None);
            assert(inst.operand2.kind == .IMM16 or inst.operand2.kind == .RP1);
            const addr = self.operand_read(inst.operand2);
            if (inst.operand1.kind == .None or self.F().cond(@enumFromInt(inst.operand1.value))) {
                self.mcycle_queue += 1; // FIXME: should not be +1 if RP1 (JP HL), i think
                self.PC = addr;
            }
        },
        .JR => {
            assert(inst.operand1.kind == .CC or inst.operand1.kind == .None);
            assert(inst.operand2.kind == .IMM8);
            // FIXME: confirm if this nonsense is necessary
            const offset: i8 = @bitCast(@as(u8, @truncate(self.operand_read(inst.operand2))));
            if (inst.operand1.kind == .None or self.F().cond(@enumFromInt(inst.operand1.value))) {
                self.mcycle_queue += 1;
                const pc = @as(i16, @bitCast(self.PC)) +% offset;
                self.PC = @bitCast(pc);
            }
        },
        .ADD_R16 => { // ADD HL, rr
            assert(inst.operand1.kind.bus_size() == 2);
            assert(inst.operand2.kind.bus_size() == 2);
            const value_p = self.operand_read(inst.operand1);
            const value_n = self.operand_read(inst.operand2);
            const value = value_p +% value_n;
            self.operand_write(inst.operand1, value);
            const flags = self.F();
            flags.N = false;
            flags.H = (value & 0xFFF) < (value_p & 0xFFF);
            flags.C = value < value_p;
        },
        .ADD_R16e => { // ADD SP, e
            assert(inst.operand1.kind.bus_size() == 2);
            assert(inst.operand2.kind.bus_size() == 1);
            const value_p: i16 = @bitCast(self.operand_read(inst.operand1));
            const value_n: i8 = @bitCast(@as(u8, @truncate(self.operand_read(inst.operand2))));
            const value = value_p +% value_n;
            self.operand_write(inst.operand1, @bitCast(value));
            const flags = self.F();
            flags.Z = false;
            flags.N = false;
            flags.H = (value & 0xF) < (value_p & 0xF);
            flags.C = (value & 0xFF) < (value_p & 0xFF);
        },
        .ADD => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always SUB A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const value_p: u8 = self.R[7];
            const value_n: u8 = @truncate(self.operand_read(inst.operand2));
            const value = value_p +% value_n;
            self.R[7] = value;
            const flags = self.F();
            flags.Z = value == 0;
            flags.N = false;
            flags.H = (value & 0x0F) < (value_p & 0x0F);
            flags.C = value < value_p;
        },
        .ADC => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always SUB A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const flags = self.F();
            const value_p: u16 = self.R[7];
            const value_n: u16 = @as(u8, @truncate(self.operand_read(inst.operand2)));
            const value = value_p + value_n + @intFromBool(flags.C);
            const half = (value_p & 0x0F) + (value_n & 0x0F) + @intFromBool(flags.C);
            self.R[7] = @truncate(value);
            flags.Z = value & 0xFF == 0;
            flags.N = false;
            flags.H = half > 0x0F;
            flags.C = value > 0xFF;
        },
        .SUB => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always SUB A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const value_p: u8 = self.R[7];
            const value_n: u8 = @truncate(self.operand_read(inst.operand2));
            const value = value_p -% value_n;
            self.R[7] = value;
            const flags = self.F();
            flags.Z = value == 0;
            flags.N = true;
            flags.H = (value & 0x0F) > (value_p & 0x0F);
            flags.C = value > value_p;
        },
        .SBC => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always SBC A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const flags = self.F();
            const value_p: u16 = self.R[7];
            const value_n: u16 = @as(u8, @truncate(self.operand_read(inst.operand2)));
            const value = value_p -% value_n -% @intFromBool(flags.C);
            const half = (value_p & 0x0F) -% (value_n & 0x0F) -% @intFromBool(flags.C);
            self.R[7] = @truncate(value);
            flags.Z = value & 0xFF == 0;
            flags.N = true;
            flags.H = half > 0x0F;
            flags.C = value > 0xFF;
        },
        .AND => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always XOR A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const value_p: u8 = self.R[7];
            const value_n: u8 = @truncate(self.operand_read(inst.operand2));
            const value = value_p & value_n;
            self.R[7] = value;
            const flags = self.F();
            flags.Z = value == 0;
            flags.N = false;
            flags.H = true;
            flags.C = false;
        },
        .XOR => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always XOR A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const value_p: u8 = self.R[7];
            const value_n: u8 = @truncate(self.operand_read(inst.operand2));
            const value = value_p ^ value_n;
            self.R[7] = value;
            const flags = self.F();
            flags.Z = value == 0;
            flags.N = false;
            flags.H = false;
            flags.C = false;
        },
        .OR => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always XOR A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const value_p: u8 = self.R[7];
            const value_n: u8 = @truncate(self.operand_read(inst.operand2));
            const value = value_p | value_n;
            self.R[7] = value;
            const flags = self.F();
            flags.Z = value == 0;
            flags.N = false;
            flags.H = false;
            flags.C = false;
        },
        .CP => {
            assert(inst.operand1.kind == .R and inst.operand1.value == 7); // always CP A, x
            assert(inst.operand2.kind == .R or inst.operand2.kind == .IMM8);
            const value_p: u8 = self.R[7];
            const value_n: u8 = @truncate(self.operand_read(inst.operand2));
            const value = value_p -% value_n;
            const flags = self.F();
            flags.Z = value == 0;
            flags.N = true;
            flags.H = (value & 0x0F) > (value_p & 0x0F);
            flags.C = value > value_p;
        },
        .PUSH => {
            assert(inst.operand1.kind == .RP2);
            const value = self.operand_read(inst.operand1);
            self.write_sp(@truncate(value >> 8));
            self.write_sp(@truncate(value));
        },
        .POP => {
            assert(inst.operand1.kind == .RP2);
            const lsb = self.read_sp();
            const msb = self.read_sp();
            self.operand_write(inst.operand1, (@as(u16, @intCast(msb)) << 8) | lsb);
        },
        .INC => {
            assert(inst.operand1.kind == .R or inst.operand1.kind == .RP1);
            const value = self.operand_read(inst.operand1) +% 1;
            self.operand_write(inst.operand1, value);
            if (inst.operand1.kind == .R) {
                const flags = self.F();
                flags.Z = (value & 0xFF) == 0;
                flags.N = false;
                flags.H = (value & 0x0F) == 0;
            }
        },
        .DEC => {
            assert(inst.operand1.kind == .R or inst.operand1.kind == .RP1);
            const value = self.operand_read(inst.operand1) -% 1;
            self.operand_write(inst.operand1, value);
            if (inst.operand1.kind == .R) {
                const flags = self.F();
                flags.Z = (value & 0xFF) == 0;
                flags.N = true;
                flags.H = (value & 0x0F) == 0xF;
            }
        },
        .DAA => {
            const flags = self.F();
            if (flags.N) {
                if (flags.C) self.R[7] -%= 0x60;
                if (flags.H) self.R[7] -%= 0x06;
            } else {
                flags.C |= (self.R[7] & 0xFF) > 0x99;
                if (flags.C) self.R[7] +%= 0x60;
                if (flags.H or (self.R[7] & 0x0F) > 0x09) self.R[7] +%= 0x06;
            }
            flags.Z = self.R[7] == 0;
            flags.H = false;
        },
        .CPL => {
            self.R[7] = ~self.R[7];
            const flags = self.F();
            flags.N = true;
            flags.H = true;
        },
        .SCF => {
            const flags = self.F();
            flags.N = false;
            flags.H = false;
            flags.C = true;
        },
        .CCF => {
            const flags = self.F();
            flags.N = false;
            flags.H = false;
            flags.C = !flags.C;
        },
        .RLCA => {
            self.R[7] = (self.R[7] << 1) | (self.R[7] >> 7);
            const flags = self.F();
            flags.Z = false;
            flags.N = false;
            flags.H = false;
            flags.C = (self.R[7] & 0x01) > 0;
        },
        .RRCA => {
            self.R[7] = (self.R[7] >> 1) | (self.R[7] << 7);
            const flags = self.F();
            flags.Z = false;
            flags.N = false;
            flags.H = false;
            flags.C = (self.R[7] & 0x80) > 0;
        },
        .RLA => {
            const flags = self.F();
            const new_carry = (self.R[7] & 0x80) > 0;
            self.R[7] = (self.R[7] << 1) | @as(u8, @intFromBool(flags.C));
            flags.Z = false;
            flags.N = false;
            flags.H = false;
            flags.C = new_carry;
        },
        .RRA => {
            const flags = self.F();
            const new_carry = (self.R[7] & 0x01) > 0;
            self.R[7] = (self.R[7] >> 1) | (@as(u8, @intFromBool(flags.C)) << 7);
            flags.Z = false;
            flags.N = false;
            flags.H = false;
            flags.C = new_carry;
        },
        .RLC => {
            assert(inst.operand1.kind == .R); // always RR r
            const flags = self.F();
            const value_p: u8 = @truncate(self.operand_read(inst.operand1));
            const value = (value_p << 1) | (value_p >> 7);
            self.operand_write(inst.operand1, value);
            flags.Z = value == 0;
            flags.N = false;
            flags.H = false;
            flags.C = (value & 0x01) > 0;
        },
        .RRC => {
            assert(inst.operand1.kind == .R); // always RR r
            const flags = self.F();
            const value_p: u8 = @truncate(self.operand_read(inst.operand1));
            const value = (value_p >> 1) | (value_p << 7);
            self.operand_write(inst.operand1, value);
            flags.Z = value == 0;
            flags.N = false;
            flags.H = false;
            flags.C = (value & 0x80) > 0;
        },
        .RL => {
            assert(inst.operand1.kind == .R); // always RR r
            const flags = self.F();
            const value_p: u8 = @truncate(self.operand_read(inst.operand1));
            const value = (value_p << 1) | @as(u8, @intFromBool(flags.C));
            self.operand_write(inst.operand1, value);
            flags.Z = value == 0;
            flags.N = false;
            flags.H = false;
            flags.C = (value_p & 0x80) > 0;
        },
        .RR => {
            assert(inst.operand1.kind == .R); // always RR r
            const flags = self.F();
            const value_p: u8 = @truncate(self.operand_read(inst.operand1));
            const value = (value_p >> 1) | (@as(u8, @intFromBool(flags.C)) << 7);
            self.operand_write(inst.operand1, value);
            flags.Z = value == 0;
            flags.N = false;
            flags.H = false;
            flags.C = (value_p & 0x01) > 0;
        },
        .SLA => {
            assert(inst.operand1.kind == .R); // always RR r
            const flags = self.F();
            const value_p: u8 = @truncate(self.operand_read(inst.operand1));
            const value = value_p << 1;
            self.operand_write(inst.operand1, value);
            flags.Z = value == 0;
            flags.N = false;
            flags.H = false;
            flags.C = (value_p & 0x80) > 0;
        },
        .SRA => {
            assert(inst.operand1.kind == .R); // always RR r
            const value_p: u8 = @truncate(self.operand_read(inst.operand1));
            const value = (value_p >> 1) | (value_p & 0x80);
            const flags = self.F();
            self.operand_write(inst.operand1, value);
            flags.Z = value == 0;
            flags.N = false;
            flags.H = false;
            flags.C = (value_p & 0x01) > 0;
        },
        .SWAP => {
            assert(inst.operand1.kind == .R); // always RR r
            const flags = self.F();
            const value_p: u8 = @truncate(self.operand_read(inst.operand1));
            const value = (value_p << 4) | (value_p >> 4);
            self.operand_write(inst.operand1, value);
            flags.Z = value == 0;
            flags.N = false;
            flags.H = false;
            flags.C = false;
        },
        .SRL => {
            assert(inst.operand1.kind == .R); // always RR r
            const flags = self.F();
            const value_p: u8 = @truncate(self.operand_read(inst.operand1));
            const value = value_p >> 1;
            self.operand_write(inst.operand1, value);
            flags.Z = value == 0;
            flags.N = false;
            flags.H = false;
            flags.C = (value_p & 0x01) > 0;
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
        .EI => {
            self.IMEQueued = true;
        },
        .DI => {
            self.IME = false;
            self.IMEQueued = false;
        },
        .RETI => {
            self.IMEQueued = true;
            const lsb = self.read_sp();
            const msb = self.read_sp();
            self.PC = (@as(u16, @intCast(msb)) << 8) | lsb;
            self.mcycle_queue += 4;
        },
        .STOP => {
            self.memory.write(Addr.DIV, 0); // STOP resets DIV
            self.Stopped = true;
        },
        .HALT => {
            self.Halted = true;
        },
        .NOP => {},
        .PREFIX => {},
        .NOIMPL => unreachable, // all implemented
    }
}

//------------------------------------------------------------------------------

pub inline fn read_pc(self: *Processor) u8 {
    defer self.PC +%= 1;
    return self.read_mem(self.PC);
}

pub inline fn read_sp(self: *Processor) u8 {
    defer self.SP +%= 1;
    return self.read_mem(self.SP);
}

pub inline fn write_sp(self: *Processor, value: u8) void {
    self.SP -%= 1;
    return self.write_mem(self.SP, value);
}

pub inline fn write_mem(self: *Processor, addr: u16, value: u8) void {
    self.mcycle_queue += 1;
    return self.memory.write(addr, value);
}

pub inline fn read_mem(self: *Processor, addr: u16) u8 {
    self.mcycle_queue += 1;
    return self.memory.read(addr);
}

pub fn operand_read(self: *Processor, op: Instruction.Operand) u16 {
    assert(op.kind.bus_size() > 0);
    assert(op.kind.bus_size() < 3);
    var value: u16 = 0;
    switch (op.kind.bus_size()) {
        1 => switch (op.kind) {
            .R => if (@as(Instruction.R, @enumFromInt(op.value)) == .HLi) {
                value = self.read_mem(self.HLr());
            } else {
                value = self.R[op.value];
            },
            .RP3 => {
                switch (@as(Instruction.RP3, @enumFromInt(op.value))) {
                    .BCi => value = self.read_mem(self.BCr()),
                    .DEi => value = self.read_mem(self.DEr()),
                    .HLpi, .HLmi => |v| {
                        const hl = self.HLr();
                        value = self.read_mem(hl);
                        self.HLw(if (v == .HLpi) hl +% 1 else hl -% 1);
                    },
                }
            },
            .FF00i_R => {
                const r: u8 = @truncate(self.operand_read(.kv(.R, op.value)));
                const addr = @as(u16, 0xFF00) | r;
                value = self.read_mem(addr);
            },
            .FF00i_IMM8 => {
                const r: u8 = @truncate(self.operand_read(.k(.IMM8)));
                const addr = @as(u16, 0xFF00) | r;
                value = self.read_mem(addr);
            },
            .IMM8 => {
                value = self.read_pc();
            },
            .IMM16i => {
                const addr = self.operand_read(.k(.IMM16));
                value = self.read_mem(addr);
            },
            else => unreachable,
        },
        2 => switch (op.kind) {
            .IMM16 => {
                const lsb = self.read_pc();
                const msb = self.read_pc();
                value = (@as(u16, msb) << 8) | lsb;
            },
            .RP1 => {
                self.mcycle_queue += 1;
                switch (@as(Instruction.RP1, @enumFromInt(op.value))) {
                    .BC => value = self.BCr(),
                    .DE => value = self.DEr(),
                    .HL => value = self.HLr(),
                    .SP => value = self.SP,
                }
            },
            .RP1_IMM8 => {
                self.mcycle_queue += 1;
                const r: i8 = @bitCast(@as(u8, @truncate(self.operand_read(.k(.IMM8)))));
                const v: i16 = @bitCast(switch (@as(Instruction.RP1, @enumFromInt(op.value))) {
                    .BC => self.BCr(),
                    .DE => self.DEr(),
                    .HL => self.HLr(),
                    .SP => self.SP,
                });
                value = @bitCast(v + r);
            },
            .RP2 => {
                self.mcycle_queue += 1;
                switch (@as(Instruction.RP2, @enumFromInt(op.value))) {
                    .BC => value = self.BCr(),
                    .DE => value = self.DEr(),
                    .HL => value = self.HLr(),
                    .AF => value = (@as(u16, @intCast(self.R[7])) << 8) | self.R[6],
                }
            },
            .IMM16i2 => panic("operand reader not implemented: {f}", .{op}),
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
                self.write_mem(self.HLr(), @truncate(value));
            } else {
                self.R[op.value] = @truncate(value);
            },
            .FF00i_R => {
                const r: u8 = @truncate(self.operand_read(.kv(.R, op.value)));
                const addr = @as(u16, 0xFF00) | r;
                self.write_mem(addr, @truncate(value));
            },
            .FF00i_IMM8 => {
                const r: u8 = @truncate(self.operand_read(.k(.IMM8)));
                const addr = @as(u16, 0xFF00) | r;
                self.write_mem(addr, @truncate(value));
            },
            .RP3 => {
                switch (@as(Instruction.RP3, @enumFromInt(op.value))) {
                    .BCi => self.write_mem(self.BCr(), @truncate(value)),
                    .DEi => self.write_mem(self.DEr(), @truncate(value)),
                    .HLpi, .HLmi => |v| {
                        const hl = self.HLr();
                        self.write_mem(hl, @truncate(value));
                        self.HLw(if (v == .HLpi) hl +% 1 else hl -% 1);
                    },
                }
            },
            .IMM16i => {
                const addr = self.operand_read(.k(.IMM16));
                self.write_mem(addr, @truncate(value));
            },
            .IMM8 => panic("operand writer not implemented: {f}", .{op}),
            else => unreachable,
        },
        2 => switch (op.kind) {
            .RP1 => {
                self.mcycle_queue += 1;
                switch (@as(Instruction.RP1, @enumFromInt(op.value))) {
                    .BC => self.BCw(value),
                    .DE => self.DEw(value),
                    .HL => self.HLw(value),
                    .SP => self.SP = value,
                }
            },
            .RP2 => {
                self.mcycle_queue += 1;
                switch (@as(Instruction.RP2, @enumFromInt(op.value))) {
                    .BC => self.BCw(value),
                    .DE => self.DEw(value),
                    .HL => self.HLw(value),
                    .AF => {
                        self.R[7] = @truncate(value >> 8); // A
                        self.R[6] = @truncate(value & 0xF0); // F
                    },
                }
            },
            .IMM16i2 => {
                const addr = self.operand_read(.k(.IMM16));
                self.write_mem(addr + 0, @truncate(value));
                self.write_mem(addr + 1, @truncate(value >> 8));
            },
            .IMM16, .RP1_IMM8 => panic("operand writer not implemented: {f}", .{op}),
            else => unreachable,
        },
        else => unreachable,
    }
}

//------------------------------------------------------------------------------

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

pub const Flags = packed struct(u8) {
    _: u4,
    C: bool,
    H: bool,
    N: bool,
    Z: bool,

    pub fn cond(self: Flags, cc: Instruction.CC) bool {
        return switch (cc) {
            .Z => self.Z,
            .NZ => !self.Z,
            .C => self.C,
            .NC => !self.C,
        };
    }

    pub fn format(self: Flags, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print(
            "{s}{s}{s}{s}{b:0>4}",
            .{
                if (self.Z) "Z" else "0",
                if (self.N) "N" else "0",
                if (self.H) "H" else "0",
                if (self.C) "C" else "0",
                self._,
            },
        );
    }
};

//------------------------------------------------------------------------------

pub fn format(self: Processor, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.print("CPU(", .{});
    try writer.print(
        "IR:{X:0>2} IE:{X:0>2} PC:{X:0>4} SP:{X:0>4} IME:{d}",
        .{ self.IR, self.IE, self.PC, self.SP, @intFromBool(self.IME) },
    );
    try writer.print(
        " B:{X:0>2} C:{X:0>2} D:{X:0>2} E:{X:0>2} H:{X:0>2} L:{X:0>2} F:{f} A:{X:0>2}",
        .{ self.R[0], self.R[1], self.R[2], self.R[3], self.R[4], self.R[5], @as(Flags, @bitCast(self.R[6])), self.R[7] },
    );
    try writer.print(")", .{});
}

//------------------------------------------------------------------------------

test {
    std.testing.refAllDecls(Processor);
}
