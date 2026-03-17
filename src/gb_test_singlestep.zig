const std = @import("std");
const panic = std.debug.panic;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

const asBytes = std.mem.asBytes;
const sliceAsBytes = std.mem.sliceAsBytes;
const nativeToLittle = std.mem.nativeToLittle;

const MMU = @import("gb_mmu.zig");
const CPU = @import("gb_cpu.zig");
const PPU = @import("gb_ppu.zig");

const TESTBIN = @embedFile("test-singlestep");

var RAM: [0x10000]u8 = undefined;

fn run_tests(passed: *usize, total: *usize) !void {
    var r = std.Io.Reader.fixed(TESTBIN);

    var case: TestFormatBinary = undefined;
    var all_passed: bool = true;

    const format_version = try r.takeInt(u16, .little);
    if (format_version != TestFormatBinary.BINARY_VERSION) {
        std.log.err(" ", .{});
        std.log.err("singlestep.bin format version error", .{});
        std.log.err("run the following command to update the file:   zig build test-singlestep-makebin", .{});
        return error.TestBinaryVersionMismatch;
    }

    while ((r.peek(1) catch return).len > 0) {
        const instruction = try r.takeInt(u16, .little);
        var ins_passed: bool = true;
        defer passed.* += @intFromBool(ins_passed);
        total.* += 1;

        const case_count = try r.takeInt(u16, .little);
        for (0..case_count) |index| {
            try case.init(&r, instruction, @truncate(index));
            if (!ins_passed) continue; // only advance reader if already failed

            var mem: FlatMemory = .init(&RAM);
            var cpu: CPU = .init(&mem.mmu);
            case.setup(&cpu);

            // m-cycles -> t-cycle ticks
            for (0..case.cycle_count * 4) |_| try cpu.tick();

            if (!case.check(&cpu)) {
                ins_passed = false;
                all_passed = false;
                std.debug.print("\n", .{});
                std.debug.print("FAILED  {X:0>4} {X:0>4}\n", .{ case.instruction, case.index });
                //std.debug.print("initial:  {f}\n", .{case.initial});
                std.debug.print("CPU ({d} cycles)\n", .{case.cycle_count});
                std.debug.print("  result:   {f}\n", .{cpu});
                std.debug.print("  expected: {f}\n", .{case.final});
                std.debug.print("RAM\n", .{});
                for (case.final.RAM[0..case.final.RAM_count]) |ram| {
                    std.debug.print(
                        "  {X:0>4}  res:{X:0>2}  exp:{X:0>2}\n",
                        .{ ram.address, cpu.mmu.read(ram.address), ram.value },
                    );
                }
            }
        }
    }

    if (!all_passed) return error.TestsFailed;
}

// these tests don't enforce inter-cycle correctness, only start/end correctness
test "simple" {
    const prev_log_level = std.testing.log_level;
    defer std.testing.log_level = prev_log_level;
    std.testing.log_level = .debug;

    var passed: usize = 0;
    var total: usize = 0;
    defer std.debug.print("\nSingle Step     PASSED  {d}/{d}\n ", .{ passed, total });

    try run_tests(&passed, &total);
}

//------------------------------------------------------------------------------
// BINARY FILE GENERATION

// TODO: V2 format with section byte sizes in headers, so you can skip tests easily
// TODO: test case iterator

// NOTE: structured to be easy to memcpy between relevant structs
// FORMAT
// all values little-endian
// 0x00     u16     binary format version
// 0x02     START: array of structures representing each source file
//          0x00    u16     instruction encoded as 0xPPII (PP=Prefix, II=Instruction)
//          0x02    u16     number of test cases for instruction
//          0x04    ARRAY: STRUCT test cases for instruction
//                  0x00    STRUCT initial cpu state (matching CPUState truncated)
//                          0x00    [8]u8   registers in order: B C D E H L F A
//                          0x08    u16     PC
//                          0x0A    u16     SP
//                          0x0C    u8      IME flag
//                          0x0D    u8      IE
//                          0x0E    u8      EI
//                          0x0F    u8      RAM state count
//                          0x10    ARRAY: STRUCT ram state (size==4)
//                                  0x00    u16 address
//                                  0x02    u8  value
//                                  0x03    u8  (padding)
//                                  END
//                          END
//                  0x??    STRUCT final cpu state, same format as initial cpu state
//                  0x??    u8      m-cycle state count
//                  0x??    ARRAY: STRUCT m-cycle state (size==4)
//                          0x00    u16     address line
//                          0x02    u8      data line
//                          0x02    u8      BITFIELD flags
//                                          (@7) read pin
//                                          (@6) write pin
//                                          (@5) memory request pin
//                                          (@4) data line not null
//                                          (@3-0 unused)
//                          END
//                  END
//          END
//  END

const usage =
    \\Usage: ./singlestep_bin_builder [options]
    \\
    \\Options:
    \\  --src-dir JSON_TEST_CASES_DIR
    \\  --dst-bin OUTPUT_BIN_FILE
    \\
;

fn fatal(comptime format: []const u8, args: anytype) noreturn {
    std.debug.print(format, args);
    std.process.exit(1);
}

pub fn main() !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const args = try std.process.argsAlloc(alloc);
    defer std.process.argsFree(alloc, args);

    var opt_src_dir: ?[]const u8 = null;
    var opt_dst_bin: ?[]const u8 = null;
    {
        var i: usize = 1;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (std.mem.eql(u8, "-h", arg) or std.mem.eql(u8, "--help", arg)) {
                try std.fs.File.stdout().writeAll(usage);
                return std.process.cleanExit();
            } else if (std.mem.eql(u8, "--src-dir", arg)) {
                i += 1;
                if (i > args.len) fatal("expected arg after '{s}'\n", .{arg});
                if (opt_src_dir != null) fatal("duplicated {s} argument\n", .{arg});
                opt_src_dir = args[i];
            } else if (std.mem.eql(u8, "--dst-bin", arg)) {
                i += 1;
                if (i > args.len) fatal("expected arg after '{s}'\n", .{arg});
                if (opt_dst_bin != null) fatal("duplicated {s} argument\n", .{arg});
                opt_dst_bin = args[i];
            } else {
                fatal("unrecognized arg: '{s}'\n", .{arg});
            }
        }
    }

    const src_dir = opt_src_dir orelse fatal("missing --src-dir\n", .{});
    const dst_bin = opt_dst_bin orelse fatal("missing --dst-bin\n", .{});

    // TODO: make a file here
    var bin_file = std.fs.cwd().createFile(dst_bin, .{}) catch |e|
        fatal("unable to open '{s}': {t}\n", .{ dst_bin, e });
    defer bin_file.close();

    // TODO: open dir and iterate over json files here, instead of using the
    // TESTFILES embed
    var json_dir = try std.fs.cwd().openDir(src_dir, .{ .iterate = true, .access_sub_paths = false });
    defer json_dir.close();
    var json_walker = try json_dir.walk(alloc);
    defer json_walker.deinit();

    _ = try bin_file.write(asBytes(&nativeToLittle(u16, TestFormatBinary.BINARY_VERSION)));

    //var max_len_ram: usize = 0; // result: 5
    //var max_len_cycles: usize = 0; // result: 6
    //defer std.debug.print("max_len_ram:    {d}\n", .{max_len_ram});
    //defer std.debug.print("max_len_cycles: {d}\n", .{max_len_cycles});

    while (try json_walker.next()) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".json")) continue;

        var file = entry.dir.openFile(entry.path, .{}) catch |e|
            fatal("unable to open '{s}': {t}\n", .{ entry.path, e });
        defer file.close();

        const json_slice = try file.readToEndAlloc(alloc, 500000);
        const json_testcases: []const TestFormatJSON =
            std.json.parseFromSliceLeaky([]const TestFormatJSON, alloc, json_slice, .{
                .ignore_unknown_fields = true,
            }) catch |e| fatal("unable to parse '{s}': {t}\n", .{ entry.path, e });

        // write file header
        var ins_pfx: u16 = 0;
        if (entry.basename.len == 10) ins_pfx = std.fmt.parseInt(u16, entry.basename[0..2], 16) catch |e|
            fatal("unable to parse prefix from filename '{s}': {t}\n", .{ entry.path, e });
        const ins_offset = entry.basename.len % 7;
        const ins_ins: u16 = std.fmt.parseInt(u16, entry.basename[ins_offset .. ins_offset + 2], 16) catch |e|
            fatal("unable to parse instruction from filename '{s}': {t}\n", .{ entry.path, e });
        _ = try bin_file.write(asBytes(&nativeToLittle(u16, (ins_pfx << 8) | ins_ins)));
        _ = try bin_file.write(asBytes(&nativeToLittle(u16, @truncate(json_testcases.len))));

        // write file contents
        for (json_testcases) |testcase| {
            // NOTE: name not necessary; name can be reconstructed from instruction
            //  label in header and index of test case
            //const name_len = try bin_file.write(testcase.name);
            //_ = try bin_file.write(std.mem.zeroes([12]u8)[name_len..]);

            for ([2]*const TestFormatJSON.CPUState{ &testcase.initial, &testcase.final }) |cpu| {
                _ = try bin_file.write(&.{ cpu.b, cpu.c, cpu.d, cpu.e, cpu.h, cpu.l, cpu.f, cpu.a });
                _ = try bin_file.write(asBytes(&nativeToLittle(u16, cpu.pc)));
                _ = try bin_file.write(asBytes(&nativeToLittle(u16, cpu.sp)));
                _ = try bin_file.write(&.{ cpu.ime, cpu.ie, cpu.ei });

                //max_len_ram = @max(cpu.ram.len, max_len_ram);
                const ram_len: u8 = @truncate(cpu.ram.len);
                _ = try bin_file.write(&.{ram_len});
                for (cpu.ram) |ram| {
                    _ = try bin_file.write(asBytes(&nativeToLittle(u16, @truncate(ram[0]))));
                    _ = try bin_file.write(&.{ @as(u8, @truncate(ram[1])), 0x00 });
                }
            }

            //max_len_cycles = @max(testcase.cycles.len, max_len_cycles);
            const cycles_len: u8 = @truncate(testcase.cycles.len);
            _ = try bin_file.write(&.{cycles_len});
            for (testcase.cycles) |*cycle| {
                _ = try bin_file.write(asBytes(&nativeToLittle(u16, cycle.@"0"))); // addr line
                _ = try bin_file.write(&.{cycle.@"1" orelse 0}); // data line
                _ = try bin_file.write(&.{@as(u8, @bitCast(TestFormatBinary.CycleEntry.Flags{
                    .read = cycle.@"2"[0] == 'r',
                    .write = cycle.@"2"[1] == 'w',
                    .memory_request = cycle.@"2"[2] == 'm',
                    .data_not_null = cycle.@"1" != null,
                    ._ = 0,
                }))});
            }
        }
    }
}

/// the structure used when parsing and testing against the binary-formatted tests
const TestFormatBinary = extern struct {
    pub const BINARY_VERSION: u16 = 1;

    instruction: u16, // 0xPPII
    index: u16,
    initial: CPUState,
    final: CPUState,
    cycle_count: u8,
    cycles: [6]CycleEntry,

    fn init(self: *TestFormatBinary, r: *std.Io.Reader, instruction: u16, index: u16) !void {
        self.* = std.mem.zeroInit(TestFormatBinary, .{
            .instruction = instruction,
            .index = index,
        });

        const initial = asBytes(&self.initial);
        _ = try r.readSliceShort(initial[0x00..0x10]);
        _ = try r.readSliceShort(initial[0x10 .. 0x10 + self.initial.RAM_count * @sizeOf(RAMEntry)]);

        const final = asBytes(&self.final);
        _ = try r.readSliceShort(final[0x00..0x10]);
        _ = try r.readSliceShort(final[0x10 .. 0x10 + self.final.RAM_count * @sizeOf(RAMEntry)]);

        const cycles = sliceAsBytes(&self.cycles);
        self.cycle_count = try r.takeByte();
        _ = try r.readSliceShort(cycles[0 .. self.cycle_count * @sizeOf(CycleEntry)]);
    }

    fn setup(self: *const TestFormatBinary, cpu: *CPU) void {
        cpu.R = self.initial.R;
        cpu.PC = self.initial.PC;
        cpu.SP = self.initial.SP;
        //cpu.IE = self.initial.IE; // "please ignore IE and IME for now"
        //cpu.IME = (self.initial.IME > 0);
        for (self.initial.RAM[0..self.initial.RAM_count]) |*ram|
            cpu.mmu.write(ram.address, ram.value);
    }

    fn check(self: *const TestFormatBinary, cpu: *const CPU) bool {
        var result: usize = 1;
        result &= @intFromBool(std.mem.eql(u8, &cpu.R, &self.final.R));
        result &= @intFromBool(cpu.PC == self.final.PC);
        result &= @intFromBool(cpu.SP == self.final.SP);
        //result &= @intFromBool(cpu.IME == (self.final.IME > 0)); // "please ignore IE and IME for now"
        for (self.final.RAM[0..self.final.RAM_count]) |*ram|
            result &= @intFromBool(cpu.mmu.read(ram.address) == ram.value);
        return result > 0;
    }

    pub const CPUState = extern struct {
        R: [8]u8,
        PC: u16,
        SP: u16,
        IME: u8,
        IE: u8,
        EI: u8,
        RAM_count: u8,
        RAM: [6]RAMEntry,

        pub fn format(self: CPUState, writer: *std.Io.Writer) std.Io.Writer.Error!void {
            try writer.print("CPU(", .{});
            try writer.print("IR:__ IE:__ PC:{X:0>4} SP:{X:0>4} IME:{d}", .{ self.PC, self.SP, self.IME });
            try writer.print(
                " B:{X:0>2} C:{X:0>2} D:{X:0>2} E:{X:0>2} H:{X:0>2} L:{X:0>2} F:{f} A:{X:0>2}",
                .{ self.R[0], self.R[1], self.R[2], self.R[3], self.R[4], self.R[5], @as(CPU.Flags, @bitCast(self.R[6])), self.R[7] },
            );
            try writer.print(")", .{});
        }
    };

    pub const RAMEntry = extern struct {
        address: u16,
        value: u8,
        _: u8,
    };

    pub const CycleEntry = extern struct {
        address: u16,
        data: u8,
        flags: Flags,

        pub const Flags = packed struct(u8) {
            read: bool,
            write: bool,
            memory_request: bool,
            data_not_null: bool,
            _: u4,
        };
    };
};

/// structure used to parse the json test files, as a transport format when
/// building the binary test files
const TestFormatJSON = struct {
    name: []const u8,
    initial: CPUState,
    final: CPUState,
    cycles: []const struct { u16, ?u8, []const u8 }, // addr, data, rwm

    pub const CPUState = struct { a: u8, b: u8, c: u8, d: u8, e: u8, f: u8, h: u8, l: u8, pc: u16, sp: u16, ime: u8 = 0, ie: u8 = 0, ei: u8 = 0, ram: []const [2]usize };
};

//------------------------------------------------------------------------------

// single step tests require unimplemented memory mapping that simply accesses
// the entire addressable range directly

pub const FlatMemory = struct {
    RAM: []u8,
    mmu: MMU,

    const vtbl: MMU.VTable = .{ .read = read, .write = write };

    pub fn init(ram: []u8) FlatMemory {
        assert(ram.len == 0x10000);
        @memset(ram, 0);
        ram[0xFF00] = 0xFF; // make sure input isn't always triggering
        return .{
            .RAM = ram,
            .mmu = .{ .vtbl = &vtbl },
        };
    }

    fn read(m: *MMU, addr: u16) u8 {
        const self: *FlatMemory = @alignCast(@fieldParentPtr("mmu", m));
        return self.RAM[addr];
    }

    fn write(m: *MMU, addr: u16, value: u8) void {
        const self: *FlatMemory = @alignCast(@fieldParentPtr("mmu", m));
        self.RAM[addr] = value;
    }
};

//------------------------------------------------------------------------------

test {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(TestFormatBinary);
    std.testing.refAllDecls(TestFormatJSON);
}
