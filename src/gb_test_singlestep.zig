const std = @import("std");
const Allocator = std.mem.Allocator;

const Processor = @import("gb_processor.zig");
const Memory = @import("gb_memory.zig");
const PPU = @import("gb_ppu.zig");

const map = @import("b_embed_map.zig").TEST_MAP_SINGLESTEP;
const TESTFILES: [map.len][]const u8 = blk: {
    var embeds: [map.len][]const u8 = undefined;
    for (map, 0..) |m, i| embeds[i] = @embedFile(m[0]);
    break :blk embeds;
};

var RAM: [0x10000]u8 = undefined;

fn run_single_test(alloc: Allocator, file: []const u8) !bool {
    const parsed = try std.json.parseFromSlice([]const TestFormat, alloc, file, .{});
    defer parsed.deinit();
    var mem: Memory.FlatMemory = .init(&RAM);

    const testcases: []const TestFormat = parsed.value;
    for (testcases) |t| {
        var cpu: Processor = .init(&mem.memory, &PPU.NullPPU);

        t.initial.setup(&cpu);

        for (t.cycles) |_| {
            try cpu.tick(); // t-cycle tick
            try cpu.tick();
            try cpu.tick();
            try cpu.tick();
        }

        if (!t.final.check(&cpu)) {
            std.log.err(" ", .{});
            std.log.err("FAILED {s}", .{t.name});
            std.log.err("initial:  {f}", .{t.initial});
            std.log.err("CPU ({d} ticks)", .{t.cycles.len});
            std.log.err("  result:   {f}", .{cpu});
            std.log.err("  expected: {f}", .{t.final});
            std.log.err("RAM", .{});
            for (t.final.ram) |ram| {
                const addr: u16 = @truncate(ram[0]);
                std.log.err("  {X:0>4}  res:{X:0>2}  exp:{X:0>2}", .{ addr, cpu.memory.read(addr), ram[1] });
            }
            return false;
        }
    }

    return true;
}

test {
    var success_count: usize = 0;
    for (TESTFILES) |file|
        success_count += @intFromBool(try run_single_test(std.testing.allocator, file));
    std.log.err(" ", .{});
    std.log.err("SUCCEEDED: {d}/{d}", .{ success_count, TESTFILES.len });
}

const TestFormat = struct {
    name: []const u8,
    initial: CPUStateInitial,
    final: CPUStateFinal,
    cycles: []const struct { u16, u8, []const u8 }, // addr, data, rwm

    const CPUStateInitial = struct {
        a: u8,
        b: u8,
        c: u8,
        d: u8,
        e: u8,
        f: u8,
        h: u8,
        l: u8,
        pc: u16,
        sp: u16,
        ime: u8,
        ie: u8,
        ram: []const [2]usize,

        fn setup(self: *const CPUStateInitial, cpu: *Processor) void {
            cpu.R[0] = self.b;
            cpu.R[1] = self.c;
            cpu.R[2] = self.d;
            cpu.R[3] = self.e;
            cpu.R[4] = self.h;
            cpu.R[5] = self.l;
            cpu.R[6] = self.f;
            cpu.R[7] = self.a;
            cpu.PC = self.pc;
            cpu.SP = self.sp;
            //cpu.IE = self.ie; // "please ignore IE and IME for now"
            //cpu.IME = (self.ime > 0);
            for (self.ram) |ram| cpu.memory.write(@truncate(ram[0]), @truncate(ram[1]));
        }

        pub fn format(self: CPUStateInitial, writer: *std.Io.Writer) std.Io.Writer.Error!void {
            try writer.print("CPU(", .{});
            try writer.print("IR:__ IE:__ PC:{X:0>4} SP:{X:0>4} IME:{d}", .{ self.pc, self.sp, self.ime });
            try writer.print(
                " B:{X:0>2} C:{X:0>2} D:{X:0>2} E:{X:0>2} H:{X:0>2} L:{X:0>2} F:{b:0>8} A:{X:0>2}",
                .{ self.b, self.c, self.d, self.e, self.h, self.l, self.f, self.a },
            );
            try writer.print(")", .{});
        }
    };

    const CPUStateFinal = struct {
        a: u8,
        b: u8,
        c: u8,
        d: u8,
        e: u8,
        f: u8,
        h: u8,
        l: u8,
        pc: u16,
        sp: u16,
        ime: u8,
        ram: []const [2]usize,

        fn check(self: *const CPUStateFinal, cpu: *const Processor) bool {
            var result: usize = 1;
            result &= @intFromBool(cpu.R[0] == self.b);
            result &= @intFromBool(cpu.R[1] == self.c);
            result &= @intFromBool(cpu.R[2] == self.d);
            result &= @intFromBool(cpu.R[3] == self.e);
            result &= @intFromBool(cpu.R[4] == self.h);
            result &= @intFromBool(cpu.R[5] == self.l);
            result &= @intFromBool(cpu.R[6] == self.f);
            result &= @intFromBool(cpu.R[7] == self.a);
            result &= @intFromBool(cpu.PC == self.pc);
            result &= @intFromBool(cpu.SP == self.sp);
            //result &= @intFromBool(cpu.IME == (self.ime > 0)); // "please ignore IE and IME for now"
            for (self.ram) |ram|
                result &= @intFromBool(cpu.memory.read(@truncate(ram[0])) == ram[1]);
            return result > 0;
        }

        pub fn format(self: CPUStateFinal, writer: *std.Io.Writer) std.Io.Writer.Error!void {
            try writer.print("CPU(", .{});
            try writer.print("IR:__ IE:__ PC:{X:0>4} SP:{X:0>4} IME:{d}", .{ self.pc, self.sp, self.ime });
            try writer.print(
                " B:{X:0>2} C:{X:0>2} D:{X:0>2} E:{X:0>2} H:{X:0>2} L:{X:0>2} F:{b:0>8} A:{X:0>2}",
                .{ self.b, self.c, self.d, self.e, self.h, self.l, self.f, self.a },
            );
            try writer.print(")", .{});
        }
    };
};
