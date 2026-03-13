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

/// no help on finding game roms, sorry
pub const ROM_MAP_GAME = [_]EmbedMap{
    .{
        "game-tetris",
        ".games/Tetris (Japan) (En).gb",
    }, // checksum: 63F9407D
    .{
        "game-mario",
        ".games/Super Mario Land (World).gb",
    }, // checksum: 90776841
    .{
        "game-drmario",
        ".games/Dr. Mario (World).gb",
    }, // checksum: 10C98DD1
    .{
        "game-zelda",
        ".games/Zelda no Densetsu - Yume o Miru Shima (Japan).gb",
    }, // checksum: 39A6684E
    //.{
    //    "game-zelda-r1",
    //    ".games/Zelda no Densetsu - Yume o Miru Shima (Japan) (Rev 1).gb",
    //}, // checksum: EA20B82A
    //.{
    //    "game-zelda-en",
    //    ".games/Legend of Zelda, The - Link's Awakening (USA, Europe).gb",
    //}, // checksum: 8CF27C90
    .{
        "game-pokemon-yellow",
        ".games/Pokemon - Yellow Version - Special Pikachu Edition (USA, Europe) (CGB+SGB Enhanced).gb",
    }, // checksum: 7D527D62
    .{
        "game-pokemon-silver",
        ".games/Pocket Monsters Gin (Japan) (SGB Enhanced) (GB Compatible).gbc",
    }, // checksum: BE1B928A
    .{
        "game-tennis",
        ".games/Tennis (World).gb",
    }, // checksum: 5009215F
    .{
        "game-kirbypinball",
        ".games/Kirby no Pinball (Japan).gb",
    }, // checksum: 8B44FB7D
    .{
        "game-dragonball",
        ".games/Dragon Ball Z - Gokuu Hishouden (Japan) (SGB Enhanced).gb",
    }, // checksum: 38DA46D7
    .{
        "game-warioland2",
        ".games/Wario Land II (USA, Europe) (SGB Enhanced).gb",
    }, // checksum: 9C54358D
    // temporary embedding of test roms so i can make golden files manually
    .{ "game-dmg-acid2", ".testing/suite/dmg-acid2/dmg-acid2.gb" },
    .{ "game-blargg-cpu-instrs", ".testing/suite/blargg/cpu_instrs/cpu_instrs.gb" },
    .{ "game-blargg-cpu-instrs-01", ".testing/suite/blargg/cpu_instrs/individual/01-special.gb" },
    .{ "game-blargg-cpu-instrs-02", ".testing/suite/blargg/cpu_instrs/individual/02-interrupts.gb" },
    .{ "game-blargg-cpu-instrs-03", ".testing/suite/blargg/cpu_instrs/individual/03-op sp,hl.gb" },
    .{ "game-blargg-cpu-instrs-04", ".testing/suite/blargg/cpu_instrs/individual/04-op r,imm.gb" },
    .{ "game-blargg-cpu-instrs-05", ".testing/suite/blargg/cpu_instrs/individual/05-op rp.gb" },
    .{ "game-blargg-cpu-instrs-06", ".testing/suite/blargg/cpu_instrs/individual/06-ld r,r.gb" },
    .{ "game-blargg-cpu-instrs-07", ".testing/suite/blargg/cpu_instrs/individual/07-jr,jp,call,ret,rst.gb" },
    .{ "game-blargg-cpu-instrs-08", ".testing/suite/blargg/cpu_instrs/individual/08-misc instrs.gb" },
    .{ "game-blargg-cpu-instrs-09", ".testing/suite/blargg/cpu_instrs/individual/09-op r,r.gb" },
    .{ "game-blargg-cpu-instrs-10", ".testing/suite/blargg/cpu_instrs/individual/10-bit ops.gb" },
    .{ "game-blargg-cpu-instrs-11", ".testing/suite/blargg/cpu_instrs/individual/11-op a,(hl).gb" },
    .{ "game-blargg-instr-timing", ".testing/suite/blargg/instr_timing/instr_timing.gb" },
    .{ "game-mooneye-mbc1-bits-bank1", ".testing/suite/mooneye-test-suite/emulator-only/mbc1/bits_bank1.gb" },
    .{ "game-mooneye-mbc1-bits-bank2", ".testing/suite/mooneye-test-suite/emulator-only/mbc1/bits_bank2.gb" },
    .{ "game-mooneye-mbc1-bits-mode", ".testing/suite/mooneye-test-suite/emulator-only/mbc1/bits_mode.gb" },
    .{ "game-mooneye-mbc1-bits-ramg", ".testing/suite/mooneye-test-suite/emulator-only/mbc1/bits_ramg.gb" },
    .{ "game-bully", ".testing/suite/bully/bully.gb" },
    .{ "game-noise-test", ".testing/gb-noise-test/noise_test.gb" },
    .{ "game-square-test", ".testing/gb-square-test/square_test.gb" },
};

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
pub const TEST_MAP_SINGLESTEP_SRC_PATH = ".testing/singlestep/v1/";
pub const TEST_MAP_SINGLESTEP_BIN_PATH = ".testing/singlestep/singlestep.bin";
pub const TEST_MAP_SINGLESTEP = [_]EmbedMap{.{ "test-singlestep", TEST_MAP_SINGLESTEP_BIN_PATH }};
