//! mapping for embedded resources needed for compilation.
//!
//! these files are only needed for building the emulator and running tests, not
//! for shipping a built emulator. if you only want to build the emulator, only
//! the boot roms are needed. see `build.zig` for details on which of the other
//! files are needed for each build command.
//!
//! the user (person using the compiler) is expected to download and provide
//! these files on their own. the main reasons for this are that the files are
//! either in a legal grey area in terms of distribution, or that they simply
//! take up an inappropriate amount of unzipped space to upload to git hosts.
//!
//! the mappings have been organized such that minimal fussing is required to
//! place them in the correct spot; the user should not have to do anything more
//! than extract them to the correct location.
const std = @import("std");
const Build = std.Build;
const ModuleImport = Build.Module.Import;

pub const EmbedMap = struct { []const u8, []const u8 };

pub inline fn make_embed_modules(b: *Build, files: []const EmbedMap) []const ModuleImport {
    var modules: [files.len]ModuleImport = undefined;
    for (files, 0..) |file, i| modules[i] = .{
        .name = file.@"0",
        .module = b.createModule(.{ .root_source_file = b.path(file.@"1") }),
    };
    return &modules;
}

// zig fmt: off
/// https://gbdev.gg8.se/files/roms/bootroms/
pub const ROM_MAP_BOOT = [_]EmbedMap{
    .{ "boot-dmg0",          ".boot/dmg0_boot.bin" },
    .{ "boot-dmg",           ".boot/dmg_boot.bin" },
    //.{ "boot-mgb",           ".boot/mgb_boot.bin" },
    //.{ "boot-cgb0",          ".boot/cgb0_boot.bin" },
    //.{ "boot-cgb",           ".boot/cgb_boot.bin" },
    //.{ "boot-cgbE",          ".boot/cgbE_boot.bin" },
    //.{ "boot-cgb-agb0",      ".boot/cgb_agb0_boot.bin" },
    //.{ "boot-cgb-agb",       ".boot/cgb_agb_boot.bin" },
    //.{ "boot-sgb",           ".boot/sgb_boot.bin" },
    //.{ "boot-sgb2",          ".boot/sgb2_boot.bin" },
    //.{ "boot-fortune",       ".boot/fortune_boot.bin" },
    //.{ "boot-gamefighter",   ".boot/gamefighter_boot.bin" },
    //.{ "boot-kongfeng-gbbc", ".boot/kongfeng_gbbc_boot.bin" },
    //.{ "boot-maxstation",    ".boot/maxstation_boot.bin" },
};
// zig fmt: on

// zig fmt: off
/// no help on finding game roms, sorry
pub const ROM_MAP_GAME = [_]EmbedMap{
    .{ "game-tetris",            ".games/Tetris (Japan) (En).gb" }, // checksum: 63F9407D
    .{ "game-mario",             ".games/Super Mario Land (World).gb" }, // checksum: 90776841
    .{ "game-drmario",           ".games/Dr. Mario (World).gb" }, // checksum: 10C98DD1
    // temporary embedding of test roms so i can make golden files manually
    .{ "game-dmg-acid2",         ".testing/suite/dmg-acid2/dmg-acid2.gb" },
    .{ "game-blargg-cpu-instrs", ".testing/suite/blargg/cpu_instrs/cpu_instrs.gb" },
    .{ "game-bully",             ".testing/suite/bully/bully.gb" },
};
// zig fmt: on

// TODO: some kind of test definition that can be used to setup the right gameboy
// configuration wrt CPU version etc.
// zig fmt: off
/// https://github.com/c-sp/game-boy-test-roms
/// currently using 7.0 release
pub const TEST_MAP_SUITE = [_]EmbedMap{
    //.{ "test-suite-dmg-acid2",    ".testing/suite/dmg-acid2/dmg-acid2.gb" },
};
// zig fmt: on

/// https://github.com/SingleStepTests/sm83
/// currently using repo at commit f9c30210245dd691661db39f5ace022c465ecc2f
pub const TEST_MAP_SINGLESTEP_BASE_PATH = ".testing/singlestep/";
pub const TEST_MAP_SINGLESTEP_BIN = [_]EmbedMap{
    .{ "test-singlestep", ".testing/singlestep/singlestep.bin" },
};
pub const TEST_MAP_SINGLESTEP = [_]EmbedMap{
    .{ "test-singlestep-00", ".testing/singlestep/v1/00.json" }, // NOP
    .{ "test-singlestep-01", ".testing/singlestep/v1/01.json" }, // LD BC, u16
    .{ "test-singlestep-02", ".testing/singlestep/v1/02.json" }, // LD (BC), A
    .{ "test-singlestep-03", ".testing/singlestep/v1/03.json" }, // INC BC
    .{ "test-singlestep-04", ".testing/singlestep/v1/04.json" }, // INC B
    .{ "test-singlestep-05", ".testing/singlestep/v1/05.json" }, // DEC B
    .{ "test-singlestep-06", ".testing/singlestep/v1/06.json" }, // LD B, u8
    .{ "test-singlestep-07", ".testing/singlestep/v1/07.json" }, // RLCA
    .{ "test-singlestep-08", ".testing/singlestep/v1/08.json" }, // LD (u16), SP
    .{ "test-singlestep-09", ".testing/singlestep/v1/09.json" }, // ADD HL, BC
    .{ "test-singlestep-0a", ".testing/singlestep/v1/0a.json" }, // LD A, (BC)
    .{ "test-singlestep-0b", ".testing/singlestep/v1/0b.json" }, // DEC BC
    .{ "test-singlestep-0c", ".testing/singlestep/v1/0c.json" }, // INC C
    .{ "test-singlestep-0d", ".testing/singlestep/v1/0d.json" }, // DEC C
    .{ "test-singlestep-0e", ".testing/singlestep/v1/0e.json" }, // LD C, u8
    .{ "test-singlestep-0f", ".testing/singlestep/v1/0f.json" }, // RRCA
    .{ "test-singlestep-10", ".testing/singlestep/v1/10.json" }, // STOP
    .{ "test-singlestep-11", ".testing/singlestep/v1/11.json" }, // LD DE, u16
    .{ "test-singlestep-12", ".testing/singlestep/v1/12.json" }, // LD (DE), A
    .{ "test-singlestep-13", ".testing/singlestep/v1/13.json" }, // INC DE
    .{ "test-singlestep-14", ".testing/singlestep/v1/14.json" }, // INC D
    .{ "test-singlestep-15", ".testing/singlestep/v1/15.json" }, // DEC D
    .{ "test-singlestep-16", ".testing/singlestep/v1/16.json" }, // LD D, u8
    .{ "test-singlestep-17", ".testing/singlestep/v1/17.json" }, // RLA
    .{ "test-singlestep-18", ".testing/singlestep/v1/18.json" }, // JR i8
    .{ "test-singlestep-19", ".testing/singlestep/v1/19.json" }, // ADD HL, DE
    .{ "test-singlestep-1a", ".testing/singlestep/v1/1a.json" }, // LD A, (DE)
    .{ "test-singlestep-1b", ".testing/singlestep/v1/1b.json" }, // DEC DE
    .{ "test-singlestep-1c", ".testing/singlestep/v1/1c.json" }, // INC E
    .{ "test-singlestep-1d", ".testing/singlestep/v1/1d.json" }, // DEC E
    .{ "test-singlestep-1e", ".testing/singlestep/v1/1e.json" }, // LD E, u8
    .{ "test-singlestep-1f", ".testing/singlestep/v1/1f.json" }, // RRA
    .{ "test-singlestep-20", ".testing/singlestep/v1/20.json" }, // JR NZ, i8
    .{ "test-singlestep-21", ".testing/singlestep/v1/21.json" }, // LD HL, u16
    .{ "test-singlestep-22", ".testing/singlestep/v1/22.json" }, // LD (HL+), A
    .{ "test-singlestep-23", ".testing/singlestep/v1/23.json" }, // INC HL
    .{ "test-singlestep-24", ".testing/singlestep/v1/24.json" }, // INC H
    .{ "test-singlestep-25", ".testing/singlestep/v1/25.json" }, // DEC H
    .{ "test-singlestep-26", ".testing/singlestep/v1/26.json" }, // LD H, u8
    .{ "test-singlestep-27", ".testing/singlestep/v1/27.json" }, // DAA
    .{ "test-singlestep-28", ".testing/singlestep/v1/28.json" }, // JR Z, i8
    .{ "test-singlestep-29", ".testing/singlestep/v1/29.json" }, // ADD HL, HL
    .{ "test-singlestep-2a", ".testing/singlestep/v1/2a.json" }, // LD A, (HL+)
    .{ "test-singlestep-2b", ".testing/singlestep/v1/2b.json" }, // DEC HL
    .{ "test-singlestep-2c", ".testing/singlestep/v1/2c.json" }, // INC L
    .{ "test-singlestep-2d", ".testing/singlestep/v1/2d.json" }, // DEC L
    .{ "test-singlestep-2e", ".testing/singlestep/v1/2e.json" }, // LD L, u8
    .{ "test-singlestep-2f", ".testing/singlestep/v1/2f.json" }, // CPL
    .{ "test-singlestep-30", ".testing/singlestep/v1/30.json" }, // JR NC, i8
    .{ "test-singlestep-31", ".testing/singlestep/v1/31.json" }, // LD SP, u16
    .{ "test-singlestep-32", ".testing/singlestep/v1/32.json" }, // LD (HL-), A
    .{ "test-singlestep-33", ".testing/singlestep/v1/33.json" }, // INC SP
    .{ "test-singlestep-34", ".testing/singlestep/v1/34.json" }, // INC (HL)
    .{ "test-singlestep-35", ".testing/singlestep/v1/35.json" }, // DEC (HL)
    .{ "test-singlestep-36", ".testing/singlestep/v1/36.json" }, // LD (HL), u8
    .{ "test-singlestep-37", ".testing/singlestep/v1/37.json" }, // SCF
    .{ "test-singlestep-38", ".testing/singlestep/v1/38.json" }, // JR C, i8
    .{ "test-singlestep-39", ".testing/singlestep/v1/39.json" }, // ADD HL, SP
    .{ "test-singlestep-3a", ".testing/singlestep/v1/3a.json" }, // LD A, (HL-)
    .{ "test-singlestep-3b", ".testing/singlestep/v1/3b.json" }, // DEC SP
    .{ "test-singlestep-3c", ".testing/singlestep/v1/3c.json" }, // INC A
    .{ "test-singlestep-3d", ".testing/singlestep/v1/3d.json" }, // DEC A
    .{ "test-singlestep-3e", ".testing/singlestep/v1/3e.json" }, // LD A, u8
    .{ "test-singlestep-3f", ".testing/singlestep/v1/3f.json" }, // CCF
    .{ "test-singlestep-40", ".testing/singlestep/v1/40.json" }, // LD block
    .{ "test-singlestep-41", ".testing/singlestep/v1/41.json" },
    .{ "test-singlestep-42", ".testing/singlestep/v1/42.json" },
    .{ "test-singlestep-43", ".testing/singlestep/v1/43.json" },
    .{ "test-singlestep-44", ".testing/singlestep/v1/44.json" },
    .{ "test-singlestep-45", ".testing/singlestep/v1/45.json" },
    .{ "test-singlestep-46", ".testing/singlestep/v1/46.json" },
    .{ "test-singlestep-47", ".testing/singlestep/v1/47.json" },
    .{ "test-singlestep-48", ".testing/singlestep/v1/48.json" },
    .{ "test-singlestep-49", ".testing/singlestep/v1/49.json" },
    .{ "test-singlestep-4a", ".testing/singlestep/v1/4a.json" },
    .{ "test-singlestep-4b", ".testing/singlestep/v1/4b.json" },
    .{ "test-singlestep-4c", ".testing/singlestep/v1/4c.json" },
    .{ "test-singlestep-4d", ".testing/singlestep/v1/4d.json" },
    .{ "test-singlestep-4e", ".testing/singlestep/v1/4e.json" },
    .{ "test-singlestep-4f", ".testing/singlestep/v1/4f.json" },
    .{ "test-singlestep-50", ".testing/singlestep/v1/50.json" },
    .{ "test-singlestep-51", ".testing/singlestep/v1/51.json" },
    .{ "test-singlestep-52", ".testing/singlestep/v1/52.json" },
    .{ "test-singlestep-53", ".testing/singlestep/v1/53.json" },
    .{ "test-singlestep-54", ".testing/singlestep/v1/54.json" },
    .{ "test-singlestep-55", ".testing/singlestep/v1/55.json" },
    .{ "test-singlestep-56", ".testing/singlestep/v1/56.json" },
    .{ "test-singlestep-57", ".testing/singlestep/v1/57.json" },
    .{ "test-singlestep-58", ".testing/singlestep/v1/58.json" },
    .{ "test-singlestep-59", ".testing/singlestep/v1/59.json" },
    .{ "test-singlestep-5a", ".testing/singlestep/v1/5a.json" },
    .{ "test-singlestep-5b", ".testing/singlestep/v1/5b.json" },
    .{ "test-singlestep-5c", ".testing/singlestep/v1/5c.json" },
    .{ "test-singlestep-5d", ".testing/singlestep/v1/5d.json" },
    .{ "test-singlestep-5e", ".testing/singlestep/v1/5e.json" },
    .{ "test-singlestep-5f", ".testing/singlestep/v1/5f.json" },
    .{ "test-singlestep-60", ".testing/singlestep/v1/60.json" },
    .{ "test-singlestep-61", ".testing/singlestep/v1/61.json" },
    .{ "test-singlestep-62", ".testing/singlestep/v1/62.json" },
    .{ "test-singlestep-63", ".testing/singlestep/v1/63.json" },
    .{ "test-singlestep-64", ".testing/singlestep/v1/64.json" },
    .{ "test-singlestep-65", ".testing/singlestep/v1/65.json" },
    .{ "test-singlestep-66", ".testing/singlestep/v1/66.json" },
    .{ "test-singlestep-67", ".testing/singlestep/v1/67.json" },
    .{ "test-singlestep-68", ".testing/singlestep/v1/68.json" },
    .{ "test-singlestep-69", ".testing/singlestep/v1/69.json" },
    .{ "test-singlestep-6a", ".testing/singlestep/v1/6a.json" },
    .{ "test-singlestep-6b", ".testing/singlestep/v1/6b.json" },
    .{ "test-singlestep-6c", ".testing/singlestep/v1/6c.json" },
    .{ "test-singlestep-6d", ".testing/singlestep/v1/6d.json" },
    .{ "test-singlestep-6e", ".testing/singlestep/v1/6e.json" },
    .{ "test-singlestep-6f", ".testing/singlestep/v1/6f.json" },
    .{ "test-singlestep-70", ".testing/singlestep/v1/70.json" },
    .{ "test-singlestep-71", ".testing/singlestep/v1/71.json" },
    .{ "test-singlestep-72", ".testing/singlestep/v1/72.json" },
    .{ "test-singlestep-73", ".testing/singlestep/v1/73.json" },
    .{ "test-singlestep-74", ".testing/singlestep/v1/74.json" },
    .{ "test-singlestep-75", ".testing/singlestep/v1/75.json" },
    .{ "test-singlestep-76", ".testing/singlestep/v1/76.json" }, // HALT
    .{ "test-singlestep-77", ".testing/singlestep/v1/77.json" },
    .{ "test-singlestep-78", ".testing/singlestep/v1/78.json" },
    .{ "test-singlestep-79", ".testing/singlestep/v1/79.json" },
    .{ "test-singlestep-7a", ".testing/singlestep/v1/7a.json" },
    .{ "test-singlestep-7b", ".testing/singlestep/v1/7b.json" },
    .{ "test-singlestep-7c", ".testing/singlestep/v1/7c.json" },
    .{ "test-singlestep-7d", ".testing/singlestep/v1/7d.json" },
    .{ "test-singlestep-7e", ".testing/singlestep/v1/7e.json" },
    .{ "test-singlestep-7f", ".testing/singlestep/v1/7f.json" }, // LD block end
    .{ "test-singlestep-80", ".testing/singlestep/v1/80.json" }, // ADD A, B
    .{ "test-singlestep-81", ".testing/singlestep/v1/81.json" }, // ADD A, C
    .{ "test-singlestep-82", ".testing/singlestep/v1/82.json" }, // ADD A, D
    .{ "test-singlestep-83", ".testing/singlestep/v1/83.json" }, // ADD A, E
    .{ "test-singlestep-84", ".testing/singlestep/v1/84.json" }, // ADD A, H
    .{ "test-singlestep-85", ".testing/singlestep/v1/85.json" }, // ADD A, L
    .{ "test-singlestep-86", ".testing/singlestep/v1/86.json" }, // ADD A, (HL)
    .{ "test-singlestep-87", ".testing/singlestep/v1/87.json" }, // ADD A, A
    //.{ "test-singlestep-88",    ".testing/singlestep/v1/88.json" }, // ADC A, B
    //.{ "test-singlestep-89",    ".testing/singlestep/v1/89.json" }, // ADC A, C
    //.{ "test-singlestep-8a",    ".testing/singlestep/v1/8a.json" }, // ADC A, D
    //.{ "test-singlestep-8b",    ".testing/singlestep/v1/8b.json" }, // ADC A, E
    //.{ "test-singlestep-8c",    ".testing/singlestep/v1/8c.json" }, // ADC A, H
    //.{ "test-singlestep-8d",    ".testing/singlestep/v1/8d.json" }, // ADC A, L
    //.{ "test-singlestep-8e",    ".testing/singlestep/v1/8e.json" }, // ADC A, (HL)
    //.{ "test-singlestep-8f",    ".testing/singlestep/v1/8f.json" }, // ADC A, A
    .{ "test-singlestep-90", ".testing/singlestep/v1/90.json" }, // SUB A, B
    .{ "test-singlestep-91", ".testing/singlestep/v1/91.json" }, // SUB A, C
    .{ "test-singlestep-92", ".testing/singlestep/v1/92.json" }, // SUB A, D
    .{ "test-singlestep-93", ".testing/singlestep/v1/93.json" }, // SUB A, E
    .{ "test-singlestep-94", ".testing/singlestep/v1/94.json" }, // SUB A, H
    .{ "test-singlestep-95", ".testing/singlestep/v1/95.json" }, // SUB A, L
    .{ "test-singlestep-96", ".testing/singlestep/v1/96.json" }, // SUB A, (HL)
    .{ "test-singlestep-97", ".testing/singlestep/v1/97.json" }, // SUB A, A
    //.{ "test-singlestep-98",    ".testing/singlestep/v1/98.json" }, // SBC A, B
    //.{ "test-singlestep-99",    ".testing/singlestep/v1/99.json" }, // SBC A, C
    //.{ "test-singlestep-9a",    ".testing/singlestep/v1/9a.json" }, // SBC A, D
    //.{ "test-singlestep-9b",    ".testing/singlestep/v1/9b.json" }, // SBC A, E
    //.{ "test-singlestep-9c",    ".testing/singlestep/v1/9c.json" }, // SBC A, H
    //.{ "test-singlestep-9d",    ".testing/singlestep/v1/9d.json" }, // SBC A, L
    //.{ "test-singlestep-9e",    ".testing/singlestep/v1/9e.json" }, // SBC A, (HL)
    //.{ "test-singlestep-9f",    ".testing/singlestep/v1/9f.json" }, // SBC A, A
    .{ "test-singlestep-a0", ".testing/singlestep/v1/a0.json" }, // AND A, B
    .{ "test-singlestep-a1", ".testing/singlestep/v1/a1.json" }, // AND A, C
    .{ "test-singlestep-a2", ".testing/singlestep/v1/a2.json" }, // AND A, D
    .{ "test-singlestep-a3", ".testing/singlestep/v1/a3.json" }, // AND A, E
    .{ "test-singlestep-a4", ".testing/singlestep/v1/a4.json" }, // AND A, H
    .{ "test-singlestep-a5", ".testing/singlestep/v1/a5.json" }, // AND A, L
    .{ "test-singlestep-a6", ".testing/singlestep/v1/a6.json" }, // AND A, (HL)
    .{ "test-singlestep-a7", ".testing/singlestep/v1/a7.json" }, // AND A, A
    .{ "test-singlestep-a8", ".testing/singlestep/v1/a8.json" }, // XOR A, B
    .{ "test-singlestep-a9", ".testing/singlestep/v1/a9.json" }, // XOR A, C
    .{ "test-singlestep-aa", ".testing/singlestep/v1/aa.json" }, // XOR A, D
    .{ "test-singlestep-ab", ".testing/singlestep/v1/ab.json" }, // XOR A, E
    .{ "test-singlestep-ac", ".testing/singlestep/v1/ac.json" }, // XOR A, H
    .{ "test-singlestep-ad", ".testing/singlestep/v1/ad.json" }, // XOR A, L
    .{ "test-singlestep-ae", ".testing/singlestep/v1/ae.json" }, // XOR A, (HL)
    .{ "test-singlestep-af", ".testing/singlestep/v1/af.json" }, // XOR A, A
    .{ "test-singlestep-b0", ".testing/singlestep/v1/b0.json" }, // OR A, B
    .{ "test-singlestep-b1", ".testing/singlestep/v1/b1.json" }, // OR A, C
    .{ "test-singlestep-b2", ".testing/singlestep/v1/b2.json" }, // OR A, D
    .{ "test-singlestep-b3", ".testing/singlestep/v1/b3.json" }, // OR A, E
    .{ "test-singlestep-b4", ".testing/singlestep/v1/b4.json" }, // OR A, H
    .{ "test-singlestep-b5", ".testing/singlestep/v1/b5.json" }, // OR A, L
    .{ "test-singlestep-b6", ".testing/singlestep/v1/b6.json" }, // OR A, (HL)
    .{ "test-singlestep-b7", ".testing/singlestep/v1/b7.json" }, // OR A, A
    .{ "test-singlestep-b8", ".testing/singlestep/v1/b8.json" }, // CP A, B
    .{ "test-singlestep-b9", ".testing/singlestep/v1/b9.json" }, // CP A, C
    .{ "test-singlestep-ba", ".testing/singlestep/v1/ba.json" }, // CP A, D
    .{ "test-singlestep-bb", ".testing/singlestep/v1/bb.json" }, // CP A, E
    .{ "test-singlestep-bc", ".testing/singlestep/v1/bc.json" }, // CP A, H
    .{ "test-singlestep-bd", ".testing/singlestep/v1/bd.json" }, // CP A, L
    .{ "test-singlestep-be", ".testing/singlestep/v1/be.json" }, // CP A, (HL)
    .{ "test-singlestep-bf", ".testing/singlestep/v1/bf.json" }, // CP A, A
    .{ "test-singlestep-c0", ".testing/singlestep/v1/c0.json" }, // RET NZ
    .{ "test-singlestep-c1", ".testing/singlestep/v1/c1.json" }, // POP BC
    .{ "test-singlestep-c2", ".testing/singlestep/v1/c2.json" }, // JP NZ, u16
    .{ "test-singlestep-c3", ".testing/singlestep/v1/c3.json" }, // JP u16
    .{ "test-singlestep-c4", ".testing/singlestep/v1/c4.json" }, // CALL NZ, u16
    .{ "test-singlestep-c5", ".testing/singlestep/v1/c5.json" }, // PUSH BC
    .{ "test-singlestep-c6", ".testing/singlestep/v1/c6.json" }, // ADD A, u8
    .{ "test-singlestep-c7", ".testing/singlestep/v1/c7.json" }, // RST 0x00
    .{ "test-singlestep-c8", ".testing/singlestep/v1/c8.json" }, // RET Z
    .{ "test-singlestep-c9", ".testing/singlestep/v1/c9.json" }, // RET
    .{ "test-singlestep-ca", ".testing/singlestep/v1/ca.json" }, // JP Z, u16
    .{ "test-singlestep-cc", ".testing/singlestep/v1/cc.json" }, // CALL Z, u16
    .{ "test-singlestep-cd", ".testing/singlestep/v1/cd.json" }, // CALL u16
    //.{ "test-singlestep-ce",    ".testing/singlestep/v1/ce.json" }, // ADC A, u8
    .{ "test-singlestep-cf", ".testing/singlestep/v1/cf.json" }, // RST 0x08
    .{ "test-singlestep-d0", ".testing/singlestep/v1/d0.json" }, // RET NC
    .{ "test-singlestep-d1", ".testing/singlestep/v1/d1.json" }, // POP DE
    .{ "test-singlestep-d2", ".testing/singlestep/v1/d2.json" }, // JP NC, u16
    .{ "test-singlestep-d4", ".testing/singlestep/v1/d4.json" }, // CALL NC, u16
    .{ "test-singlestep-d5", ".testing/singlestep/v1/d5.json" }, // PUSH DE
    .{ "test-singlestep-d6", ".testing/singlestep/v1/d6.json" }, // SUB A, u8
    .{ "test-singlestep-d7", ".testing/singlestep/v1/d7.json" }, // RST 0x10
    .{ "test-singlestep-d8", ".testing/singlestep/v1/d8.json" }, // RET C
    .{ "test-singlestep-d9", ".testing/singlestep/v1/d9.json" }, // RETI
    .{ "test-singlestep-da", ".testing/singlestep/v1/da.json" }, // JP C, u16
    .{ "test-singlestep-dc", ".testing/singlestep/v1/dc.json" }, // CALL C, u16
    //.{ "test-singlestep-de",    ".testing/singlestep/v1/de.json" }, // SBC A, u8
    .{ "test-singlestep-df", ".testing/singlestep/v1/df.json" }, // RST 0x18
    .{ "test-singlestep-e0", ".testing/singlestep/v1/e0.json" }, // LD (0xFF00+u8), A
    .{ "test-singlestep-e1", ".testing/singlestep/v1/e1.json" }, // POP HL
    .{ "test-singlestep-e2", ".testing/singlestep/v1/e2.json" }, // LD (0xFF00+C), A
    .{ "test-singlestep-e5", ".testing/singlestep/v1/e5.json" }, // PUSH HL
    .{ "test-singlestep-e6", ".testing/singlestep/v1/e6.json" }, // AND A, u8
    .{ "test-singlestep-e7", ".testing/singlestep/v1/e7.json" }, // RST 0x20
    .{ "test-singlestep-e8", ".testing/singlestep/v1/e8.json" }, // ADD SP, i8
    .{ "test-singlestep-e9", ".testing/singlestep/v1/e9.json" }, // JP HL
    .{ "test-singlestep-ea", ".testing/singlestep/v1/ea.json" }, // LD (u16), A
    .{ "test-singlestep-ee", ".testing/singlestep/v1/ee.json" }, // XOR A, u8
    .{ "test-singlestep-ef", ".testing/singlestep/v1/ef.json" }, // RST 0x28
    .{ "test-singlestep-f0", ".testing/singlestep/v1/f0.json" }, // LD A, (0xFF00+u8)
    .{ "test-singlestep-f1", ".testing/singlestep/v1/f1.json" }, // POP AF
    .{ "test-singlestep-f2", ".testing/singlestep/v1/f2.json" }, // LD A, (0xFF00+C)
    .{ "test-singlestep-f3", ".testing/singlestep/v1/f3.json" }, // DI
    .{ "test-singlestep-f5", ".testing/singlestep/v1/f5.json" }, // PUSH AF
    .{ "test-singlestep-f6", ".testing/singlestep/v1/f6.json" }, // OR A, u8
    .{ "test-singlestep-f7", ".testing/singlestep/v1/f7.json" }, // RST 0x30
    .{ "test-singlestep-f8", ".testing/singlestep/v1/f8.json" }, // LD HL, SP+i8
    .{ "test-singlestep-f9", ".testing/singlestep/v1/f9.json" }, // LD SP, HL
    .{ "test-singlestep-fa", ".testing/singlestep/v1/fa.json" }, // LD A, (u16)
    //.{ "test-singlestep-fb",    ".testing/singlestep/v1/fb.json" }, // EI, WARN: adds "ei" field to "final"
    .{ "test-singlestep-fe", ".testing/singlestep/v1/fe.json" }, // CP A, u8
    .{ "test-singlestep-ff", ".testing/singlestep/v1/ff.json" }, // RST 0x38
    .{ "test-singlestep-cb-00", ".testing/singlestep/v1/cb 00.json" }, // RLC B
    .{ "test-singlestep-cb-01", ".testing/singlestep/v1/cb 01.json" }, // RLC C
    .{ "test-singlestep-cb-02", ".testing/singlestep/v1/cb 02.json" }, // RLC D
    .{ "test-singlestep-cb-03", ".testing/singlestep/v1/cb 03.json" }, // RLC E
    .{ "test-singlestep-cb-04", ".testing/singlestep/v1/cb 04.json" }, // RLC H
    .{ "test-singlestep-cb-05", ".testing/singlestep/v1/cb 05.json" }, // RLC L
    .{ "test-singlestep-cb-06", ".testing/singlestep/v1/cb 06.json" }, // RLC (HL)
    .{ "test-singlestep-cb-07", ".testing/singlestep/v1/cb 07.json" }, // RLC A
    .{ "test-singlestep-cb-08", ".testing/singlestep/v1/cb 08.json" }, // RRC B
    .{ "test-singlestep-cb-09", ".testing/singlestep/v1/cb 09.json" }, // RRC C
    .{ "test-singlestep-cb-0a", ".testing/singlestep/v1/cb 0a.json" }, // RRC D
    .{ "test-singlestep-cb-0b", ".testing/singlestep/v1/cb 0b.json" }, // RRC E
    .{ "test-singlestep-cb-0c", ".testing/singlestep/v1/cb 0c.json" }, // RRC H
    .{ "test-singlestep-cb-0d", ".testing/singlestep/v1/cb 0d.json" }, // RRC L
    .{ "test-singlestep-cb-0e", ".testing/singlestep/v1/cb 0e.json" }, // RRC (HL)
    .{ "test-singlestep-cb-0f", ".testing/singlestep/v1/cb 0f.json" }, // RRC A
    .{ "test-singlestep-cb-10", ".testing/singlestep/v1/cb 10.json" }, // RL B
    .{ "test-singlestep-cb-11", ".testing/singlestep/v1/cb 11.json" }, // RL C
    .{ "test-singlestep-cb-12", ".testing/singlestep/v1/cb 12.json" }, // RL D
    .{ "test-singlestep-cb-13", ".testing/singlestep/v1/cb 13.json" }, // RL E
    .{ "test-singlestep-cb-14", ".testing/singlestep/v1/cb 14.json" }, // RL H
    .{ "test-singlestep-cb-15", ".testing/singlestep/v1/cb 15.json" }, // RL L
    .{ "test-singlestep-cb-16", ".testing/singlestep/v1/cb 16.json" }, // RL (HL)
    .{ "test-singlestep-cb-17", ".testing/singlestep/v1/cb 17.json" }, // RL A
    .{ "test-singlestep-cb-18", ".testing/singlestep/v1/cb 18.json" }, // RR B
    .{ "test-singlestep-cb-19", ".testing/singlestep/v1/cb 19.json" }, // RR C
    .{ "test-singlestep-cb-1a", ".testing/singlestep/v1/cb 1a.json" }, // RR D
    .{ "test-singlestep-cb-1b", ".testing/singlestep/v1/cb 1b.json" }, // RR E
    .{ "test-singlestep-cb-1c", ".testing/singlestep/v1/cb 1c.json" }, // RR H
    .{ "test-singlestep-cb-1d", ".testing/singlestep/v1/cb 1d.json" }, // RR L
    .{ "test-singlestep-cb-1e", ".testing/singlestep/v1/cb 1e.json" }, // RR (HL)
    .{ "test-singlestep-cb-1f", ".testing/singlestep/v1/cb 1f.json" }, // RR A
    .{ "test-singlestep-cb-20", ".testing/singlestep/v1/cb 20.json" }, // SLA B
    .{ "test-singlestep-cb-21", ".testing/singlestep/v1/cb 21.json" }, // SLA C
    .{ "test-singlestep-cb-22", ".testing/singlestep/v1/cb 22.json" }, // SLA D
    .{ "test-singlestep-cb-23", ".testing/singlestep/v1/cb 23.json" }, // SLA E
    .{ "test-singlestep-cb-24", ".testing/singlestep/v1/cb 24.json" }, // SLA H
    .{ "test-singlestep-cb-25", ".testing/singlestep/v1/cb 25.json" }, // SLA L
    .{ "test-singlestep-cb-26", ".testing/singlestep/v1/cb 26.json" }, // SLA (HL)
    .{ "test-singlestep-cb-27", ".testing/singlestep/v1/cb 27.json" }, // SLA A
    .{ "test-singlestep-cb-28", ".testing/singlestep/v1/cb 28.json" }, // SRA B
    .{ "test-singlestep-cb-29", ".testing/singlestep/v1/cb 29.json" }, // SRA C
    .{ "test-singlestep-cb-2a", ".testing/singlestep/v1/cb 2a.json" }, // SRA D
    .{ "test-singlestep-cb-2b", ".testing/singlestep/v1/cb 2b.json" }, // SRA E
    .{ "test-singlestep-cb-2c", ".testing/singlestep/v1/cb 2c.json" }, // SRA H
    .{ "test-singlestep-cb-2d", ".testing/singlestep/v1/cb 2d.json" }, // SRA L
    .{ "test-singlestep-cb-2e", ".testing/singlestep/v1/cb 2e.json" }, // SRA (HL)
    .{ "test-singlestep-cb-2f", ".testing/singlestep/v1/cb 2f.json" }, // SRA A
    .{ "test-singlestep-cb-30", ".testing/singlestep/v1/cb 30.json" }, // SWAP B
    .{ "test-singlestep-cb-31", ".testing/singlestep/v1/cb 31.json" }, // SWAP C
    .{ "test-singlestep-cb-32", ".testing/singlestep/v1/cb 32.json" }, // SWAP D
    .{ "test-singlestep-cb-33", ".testing/singlestep/v1/cb 33.json" }, // SWAP E
    .{ "test-singlestep-cb-34", ".testing/singlestep/v1/cb 34.json" }, // SWAP H
    .{ "test-singlestep-cb-35", ".testing/singlestep/v1/cb 35.json" }, // SWAP L
    .{ "test-singlestep-cb-36", ".testing/singlestep/v1/cb 36.json" }, // SWAP (HL)
    .{ "test-singlestep-cb-37", ".testing/singlestep/v1/cb 37.json" }, // SWAP A
    .{ "test-singlestep-cb-38", ".testing/singlestep/v1/cb 38.json" }, // SRL B
    .{ "test-singlestep-cb-39", ".testing/singlestep/v1/cb 39.json" }, // SRL C
    .{ "test-singlestep-cb-3a", ".testing/singlestep/v1/cb 3a.json" }, // SRL D
    .{ "test-singlestep-cb-3b", ".testing/singlestep/v1/cb 3b.json" }, // SRL E
    .{ "test-singlestep-cb-3c", ".testing/singlestep/v1/cb 3c.json" }, // SRL H
    .{ "test-singlestep-cb-3d", ".testing/singlestep/v1/cb 3d.json" }, // SRL L
    .{ "test-singlestep-cb-3e", ".testing/singlestep/v1/cb 3e.json" }, // SRL (HL)
    .{ "test-singlestep-cb-3f", ".testing/singlestep/v1/cb 3f.json" }, // SRL A
    .{ "test-singlestep-cb-40", ".testing/singlestep/v1/cb 40.json" }, // BIT block
    .{ "test-singlestep-cb-41", ".testing/singlestep/v1/cb 41.json" },
    .{ "test-singlestep-cb-42", ".testing/singlestep/v1/cb 42.json" },
    .{ "test-singlestep-cb-43", ".testing/singlestep/v1/cb 43.json" },
    .{ "test-singlestep-cb-44", ".testing/singlestep/v1/cb 44.json" },
    .{ "test-singlestep-cb-45", ".testing/singlestep/v1/cb 45.json" },
    .{ "test-singlestep-cb-46", ".testing/singlestep/v1/cb 46.json" },
    .{ "test-singlestep-cb-47", ".testing/singlestep/v1/cb 47.json" },
    .{ "test-singlestep-cb-48", ".testing/singlestep/v1/cb 48.json" },
    .{ "test-singlestep-cb-49", ".testing/singlestep/v1/cb 49.json" },
    .{ "test-singlestep-cb-4a", ".testing/singlestep/v1/cb 4a.json" },
    .{ "test-singlestep-cb-4b", ".testing/singlestep/v1/cb 4b.json" },
    .{ "test-singlestep-cb-4c", ".testing/singlestep/v1/cb 4c.json" },
    .{ "test-singlestep-cb-4d", ".testing/singlestep/v1/cb 4d.json" },
    .{ "test-singlestep-cb-4e", ".testing/singlestep/v1/cb 4e.json" },
    .{ "test-singlestep-cb-4f", ".testing/singlestep/v1/cb 4f.json" },
    .{ "test-singlestep-cb-50", ".testing/singlestep/v1/cb 50.json" },
    .{ "test-singlestep-cb-51", ".testing/singlestep/v1/cb 51.json" },
    .{ "test-singlestep-cb-52", ".testing/singlestep/v1/cb 52.json" },
    .{ "test-singlestep-cb-53", ".testing/singlestep/v1/cb 53.json" },
    .{ "test-singlestep-cb-54", ".testing/singlestep/v1/cb 54.json" },
    .{ "test-singlestep-cb-55", ".testing/singlestep/v1/cb 55.json" },
    .{ "test-singlestep-cb-56", ".testing/singlestep/v1/cb 56.json" },
    .{ "test-singlestep-cb-57", ".testing/singlestep/v1/cb 57.json" },
    .{ "test-singlestep-cb-58", ".testing/singlestep/v1/cb 58.json" },
    .{ "test-singlestep-cb-59", ".testing/singlestep/v1/cb 59.json" },
    .{ "test-singlestep-cb-5a", ".testing/singlestep/v1/cb 5a.json" },
    .{ "test-singlestep-cb-5b", ".testing/singlestep/v1/cb 5b.json" },
    .{ "test-singlestep-cb-5c", ".testing/singlestep/v1/cb 5c.json" },
    .{ "test-singlestep-cb-5d", ".testing/singlestep/v1/cb 5d.json" },
    .{ "test-singlestep-cb-5e", ".testing/singlestep/v1/cb 5e.json" },
    .{ "test-singlestep-cb-5f", ".testing/singlestep/v1/cb 5f.json" },
    .{ "test-singlestep-cb-60", ".testing/singlestep/v1/cb 60.json" },
    .{ "test-singlestep-cb-61", ".testing/singlestep/v1/cb 61.json" },
    .{ "test-singlestep-cb-62", ".testing/singlestep/v1/cb 62.json" },
    .{ "test-singlestep-cb-63", ".testing/singlestep/v1/cb 63.json" },
    .{ "test-singlestep-cb-64", ".testing/singlestep/v1/cb 64.json" },
    .{ "test-singlestep-cb-65", ".testing/singlestep/v1/cb 65.json" },
    .{ "test-singlestep-cb-66", ".testing/singlestep/v1/cb 66.json" },
    .{ "test-singlestep-cb-67", ".testing/singlestep/v1/cb 67.json" },
    .{ "test-singlestep-cb-68", ".testing/singlestep/v1/cb 68.json" },
    .{ "test-singlestep-cb-69", ".testing/singlestep/v1/cb 69.json" },
    .{ "test-singlestep-cb-6a", ".testing/singlestep/v1/cb 6a.json" },
    .{ "test-singlestep-cb-6b", ".testing/singlestep/v1/cb 6b.json" },
    .{ "test-singlestep-cb-6c", ".testing/singlestep/v1/cb 6c.json" },
    .{ "test-singlestep-cb-6d", ".testing/singlestep/v1/cb 6d.json" },
    .{ "test-singlestep-cb-6e", ".testing/singlestep/v1/cb 6e.json" },
    .{ "test-singlestep-cb-6f", ".testing/singlestep/v1/cb 6f.json" },
    .{ "test-singlestep-cb-70", ".testing/singlestep/v1/cb 70.json" },
    .{ "test-singlestep-cb-71", ".testing/singlestep/v1/cb 71.json" },
    .{ "test-singlestep-cb-72", ".testing/singlestep/v1/cb 72.json" },
    .{ "test-singlestep-cb-73", ".testing/singlestep/v1/cb 73.json" },
    .{ "test-singlestep-cb-74", ".testing/singlestep/v1/cb 74.json" },
    .{ "test-singlestep-cb-75", ".testing/singlestep/v1/cb 75.json" },
    .{ "test-singlestep-cb-76", ".testing/singlestep/v1/cb 76.json" },
    .{ "test-singlestep-cb-77", ".testing/singlestep/v1/cb 77.json" },
    .{ "test-singlestep-cb-78", ".testing/singlestep/v1/cb 78.json" },
    .{ "test-singlestep-cb-79", ".testing/singlestep/v1/cb 79.json" },
    .{ "test-singlestep-cb-7a", ".testing/singlestep/v1/cb 7a.json" },
    .{ "test-singlestep-cb-7b", ".testing/singlestep/v1/cb 7b.json" },
    .{ "test-singlestep-cb-7c", ".testing/singlestep/v1/cb 7c.json" },
    .{ "test-singlestep-cb-7d", ".testing/singlestep/v1/cb 7d.json" },
    .{ "test-singlestep-cb-7e", ".testing/singlestep/v1/cb 7e.json" },
    .{ "test-singlestep-cb-7f", ".testing/singlestep/v1/cb 7f.json" },
    .{ "test-singlestep-cb-80", ".testing/singlestep/v1/cb 80.json" }, // RES block
    .{ "test-singlestep-cb-81", ".testing/singlestep/v1/cb 81.json" },
    .{ "test-singlestep-cb-82", ".testing/singlestep/v1/cb 82.json" },
    .{ "test-singlestep-cb-83", ".testing/singlestep/v1/cb 83.json" },
    .{ "test-singlestep-cb-84", ".testing/singlestep/v1/cb 84.json" },
    .{ "test-singlestep-cb-85", ".testing/singlestep/v1/cb 85.json" },
    .{ "test-singlestep-cb-86", ".testing/singlestep/v1/cb 86.json" },
    .{ "test-singlestep-cb-87", ".testing/singlestep/v1/cb 87.json" },
    .{ "test-singlestep-cb-88", ".testing/singlestep/v1/cb 88.json" },
    .{ "test-singlestep-cb-89", ".testing/singlestep/v1/cb 89.json" },
    .{ "test-singlestep-cb-8a", ".testing/singlestep/v1/cb 8a.json" },
    .{ "test-singlestep-cb-8b", ".testing/singlestep/v1/cb 8b.json" },
    .{ "test-singlestep-cb-8c", ".testing/singlestep/v1/cb 8c.json" },
    .{ "test-singlestep-cb-8d", ".testing/singlestep/v1/cb 8d.json" },
    .{ "test-singlestep-cb-8e", ".testing/singlestep/v1/cb 8e.json" },
    .{ "test-singlestep-cb-8f", ".testing/singlestep/v1/cb 8f.json" },
    .{ "test-singlestep-cb-90", ".testing/singlestep/v1/cb 90.json" },
    .{ "test-singlestep-cb-91", ".testing/singlestep/v1/cb 91.json" },
    .{ "test-singlestep-cb-92", ".testing/singlestep/v1/cb 92.json" },
    .{ "test-singlestep-cb-93", ".testing/singlestep/v1/cb 93.json" },
    .{ "test-singlestep-cb-94", ".testing/singlestep/v1/cb 94.json" },
    .{ "test-singlestep-cb-95", ".testing/singlestep/v1/cb 95.json" },
    .{ "test-singlestep-cb-96", ".testing/singlestep/v1/cb 96.json" },
    .{ "test-singlestep-cb-97", ".testing/singlestep/v1/cb 97.json" },
    .{ "test-singlestep-cb-98", ".testing/singlestep/v1/cb 98.json" },
    .{ "test-singlestep-cb-99", ".testing/singlestep/v1/cb 99.json" },
    .{ "test-singlestep-cb-9a", ".testing/singlestep/v1/cb 9a.json" },
    .{ "test-singlestep-cb-9b", ".testing/singlestep/v1/cb 9b.json" },
    .{ "test-singlestep-cb-9c", ".testing/singlestep/v1/cb 9c.json" },
    .{ "test-singlestep-cb-9d", ".testing/singlestep/v1/cb 9d.json" },
    .{ "test-singlestep-cb-9e", ".testing/singlestep/v1/cb 9e.json" },
    .{ "test-singlestep-cb-9f", ".testing/singlestep/v1/cb 9f.json" },
    .{ "test-singlestep-cb-a0", ".testing/singlestep/v1/cb a0.json" },
    .{ "test-singlestep-cb-a1", ".testing/singlestep/v1/cb a1.json" },
    .{ "test-singlestep-cb-a2", ".testing/singlestep/v1/cb a2.json" },
    .{ "test-singlestep-cb-a3", ".testing/singlestep/v1/cb a3.json" },
    .{ "test-singlestep-cb-a4", ".testing/singlestep/v1/cb a4.json" },
    .{ "test-singlestep-cb-a5", ".testing/singlestep/v1/cb a5.json" },
    .{ "test-singlestep-cb-a6", ".testing/singlestep/v1/cb a6.json" },
    .{ "test-singlestep-cb-a7", ".testing/singlestep/v1/cb a7.json" },
    .{ "test-singlestep-cb-a8", ".testing/singlestep/v1/cb a8.json" },
    .{ "test-singlestep-cb-a9", ".testing/singlestep/v1/cb a9.json" },
    .{ "test-singlestep-cb-aa", ".testing/singlestep/v1/cb aa.json" },
    .{ "test-singlestep-cb-ab", ".testing/singlestep/v1/cb ab.json" },
    .{ "test-singlestep-cb-ac", ".testing/singlestep/v1/cb ac.json" },
    .{ "test-singlestep-cb-ad", ".testing/singlestep/v1/cb ad.json" },
    .{ "test-singlestep-cb-ae", ".testing/singlestep/v1/cb ae.json" },
    .{ "test-singlestep-cb-af", ".testing/singlestep/v1/cb af.json" },
    .{ "test-singlestep-cb-b0", ".testing/singlestep/v1/cb b0.json" },
    .{ "test-singlestep-cb-b1", ".testing/singlestep/v1/cb b1.json" },
    .{ "test-singlestep-cb-b2", ".testing/singlestep/v1/cb b2.json" },
    .{ "test-singlestep-cb-b3", ".testing/singlestep/v1/cb b3.json" },
    .{ "test-singlestep-cb-b4", ".testing/singlestep/v1/cb b4.json" },
    .{ "test-singlestep-cb-b5", ".testing/singlestep/v1/cb b5.json" },
    .{ "test-singlestep-cb-b6", ".testing/singlestep/v1/cb b6.json" },
    .{ "test-singlestep-cb-b7", ".testing/singlestep/v1/cb b7.json" },
    .{ "test-singlestep-cb-b8", ".testing/singlestep/v1/cb b8.json" },
    .{ "test-singlestep-cb-b9", ".testing/singlestep/v1/cb b9.json" },
    .{ "test-singlestep-cb-ba", ".testing/singlestep/v1/cb ba.json" },
    .{ "test-singlestep-cb-bb", ".testing/singlestep/v1/cb bb.json" },
    .{ "test-singlestep-cb-bc", ".testing/singlestep/v1/cb bc.json" },
    .{ "test-singlestep-cb-bd", ".testing/singlestep/v1/cb bd.json" },
    .{ "test-singlestep-cb-be", ".testing/singlestep/v1/cb be.json" },
    .{ "test-singlestep-cb-bf", ".testing/singlestep/v1/cb bf.json" },
    .{ "test-singlestep-cb-c0", ".testing/singlestep/v1/cb c0.json" }, // SET block
    .{ "test-singlestep-cb-c1", ".testing/singlestep/v1/cb c1.json" },
    .{ "test-singlestep-cb-c2", ".testing/singlestep/v1/cb c2.json" },
    .{ "test-singlestep-cb-c3", ".testing/singlestep/v1/cb c3.json" },
    .{ "test-singlestep-cb-c4", ".testing/singlestep/v1/cb c4.json" },
    .{ "test-singlestep-cb-c5", ".testing/singlestep/v1/cb c5.json" },
    .{ "test-singlestep-cb-c6", ".testing/singlestep/v1/cb c6.json" },
    .{ "test-singlestep-cb-c7", ".testing/singlestep/v1/cb c7.json" },
    .{ "test-singlestep-cb-c8", ".testing/singlestep/v1/cb c8.json" },
    .{ "test-singlestep-cb-c9", ".testing/singlestep/v1/cb c9.json" },
    .{ "test-singlestep-cb-ca", ".testing/singlestep/v1/cb ca.json" },
    .{ "test-singlestep-cb-cb", ".testing/singlestep/v1/cb cb.json" },
    .{ "test-singlestep-cb-cc", ".testing/singlestep/v1/cb cc.json" },
    .{ "test-singlestep-cb-cd", ".testing/singlestep/v1/cb cd.json" },
    .{ "test-singlestep-cb-ce", ".testing/singlestep/v1/cb ce.json" },
    .{ "test-singlestep-cb-cf", ".testing/singlestep/v1/cb cf.json" },
    .{ "test-singlestep-cb-d0", ".testing/singlestep/v1/cb d0.json" },
    .{ "test-singlestep-cb-d1", ".testing/singlestep/v1/cb d1.json" },
    .{ "test-singlestep-cb-d2", ".testing/singlestep/v1/cb d2.json" },
    .{ "test-singlestep-cb-d3", ".testing/singlestep/v1/cb d3.json" },
    .{ "test-singlestep-cb-d4", ".testing/singlestep/v1/cb d4.json" },
    .{ "test-singlestep-cb-d5", ".testing/singlestep/v1/cb d5.json" },
    .{ "test-singlestep-cb-d6", ".testing/singlestep/v1/cb d6.json" },
    .{ "test-singlestep-cb-d7", ".testing/singlestep/v1/cb d7.json" },
    .{ "test-singlestep-cb-d8", ".testing/singlestep/v1/cb d8.json" },
    .{ "test-singlestep-cb-d9", ".testing/singlestep/v1/cb d9.json" },
    .{ "test-singlestep-cb-da", ".testing/singlestep/v1/cb da.json" },
    .{ "test-singlestep-cb-db", ".testing/singlestep/v1/cb db.json" },
    .{ "test-singlestep-cb-dc", ".testing/singlestep/v1/cb dc.json" },
    .{ "test-singlestep-cb-dd", ".testing/singlestep/v1/cb dd.json" },
    .{ "test-singlestep-cb-de", ".testing/singlestep/v1/cb de.json" },
    .{ "test-singlestep-cb-df", ".testing/singlestep/v1/cb df.json" },
    .{ "test-singlestep-cb-e0", ".testing/singlestep/v1/cb e0.json" },
    .{ "test-singlestep-cb-e1", ".testing/singlestep/v1/cb e1.json" },
    .{ "test-singlestep-cb-e2", ".testing/singlestep/v1/cb e2.json" },
    .{ "test-singlestep-cb-e3", ".testing/singlestep/v1/cb e3.json" },
    .{ "test-singlestep-cb-e4", ".testing/singlestep/v1/cb e4.json" },
    .{ "test-singlestep-cb-e5", ".testing/singlestep/v1/cb e5.json" },
    .{ "test-singlestep-cb-e6", ".testing/singlestep/v1/cb e6.json" },
    .{ "test-singlestep-cb-e7", ".testing/singlestep/v1/cb e7.json" },
    .{ "test-singlestep-cb-e8", ".testing/singlestep/v1/cb e8.json" },
    .{ "test-singlestep-cb-e9", ".testing/singlestep/v1/cb e9.json" },
    .{ "test-singlestep-cb-ea", ".testing/singlestep/v1/cb ea.json" },
    .{ "test-singlestep-cb-eb", ".testing/singlestep/v1/cb eb.json" },
    .{ "test-singlestep-cb-ec", ".testing/singlestep/v1/cb ec.json" },
    .{ "test-singlestep-cb-ed", ".testing/singlestep/v1/cb ed.json" },
    .{ "test-singlestep-cb-ee", ".testing/singlestep/v1/cb ee.json" },
    .{ "test-singlestep-cb-ef", ".testing/singlestep/v1/cb ef.json" },
    .{ "test-singlestep-cb-f0", ".testing/singlestep/v1/cb f0.json" },
    .{ "test-singlestep-cb-f1", ".testing/singlestep/v1/cb f1.json" },
    .{ "test-singlestep-cb-f2", ".testing/singlestep/v1/cb f2.json" },
    .{ "test-singlestep-cb-f3", ".testing/singlestep/v1/cb f3.json" },
    .{ "test-singlestep-cb-f4", ".testing/singlestep/v1/cb f4.json" },
    .{ "test-singlestep-cb-f5", ".testing/singlestep/v1/cb f5.json" },
    .{ "test-singlestep-cb-f6", ".testing/singlestep/v1/cb f6.json" },
    .{ "test-singlestep-cb-f7", ".testing/singlestep/v1/cb f7.json" },
    .{ "test-singlestep-cb-f8", ".testing/singlestep/v1/cb f8.json" },
    .{ "test-singlestep-cb-f9", ".testing/singlestep/v1/cb f9.json" },
    .{ "test-singlestep-cb-fa", ".testing/singlestep/v1/cb fa.json" },
    .{ "test-singlestep-cb-fb", ".testing/singlestep/v1/cb fb.json" },
    .{ "test-singlestep-cb-fc", ".testing/singlestep/v1/cb fc.json" },
    .{ "test-singlestep-cb-fd", ".testing/singlestep/v1/cb fd.json" },
    .{ "test-singlestep-cb-fe", ".testing/singlestep/v1/cb fe.json" },
    .{ "test-singlestep-cb-ff", ".testing/singlestep/v1/cb ff.json" },
    // NOTE: non-existent test files for illegal opcodes
    //.{ "test-singlestep-cb",    ".testing/singlestep/v1/cb.json" },
    //.{ "test-singlestep-d3",    ".testing/singlestep/v1/d3.json" },
    //.{ "test-singlestep-db",    ".testing/singlestep/v1/db.json" },
    //.{ "test-singlestep-dd",    ".testing/singlestep/v1/dd.json" },
    //.{ "test-singlestep-e3",    ".testing/singlestep/v1/e3.json" },
    //.{ "test-singlestep-e4",    ".testing/singlestep/v1/e4.json" },
    //.{ "test-singlestep-eb",    ".testing/singlestep/v1/eb.json" },
    //.{ "test-singlestep-ec",    ".testing/singlestep/v1/ec.json" },
    //.{ "test-singlestep-ed",    ".testing/singlestep/v1/ed.json" },
    //.{ "test-singlestep-f4",    ".testing/singlestep/v1/f4.json" },
    //.{ "test-singlestep-fc",    ".testing/singlestep/v1/fc.json" },
    //.{ "test-singlestep-fd",    ".testing/singlestep/v1/fd.json" },
};
