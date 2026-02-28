const std = @import("std");
const builtin = @import("builtin");

const Build = std.Build;
const ResolvedTarget = Build.ResolvedTarget;
const OptimizeMode = std.builtin.OptimizeMode;
const Step = Build.Step;
const StepMakeOptions = Build.Step.MakeOptions;
const StepCompile = Build.Step.Compile;
const Module = Build.Module;
const ModuleCreateOptions = Build.Module.CreateOptions;
const ModuleImport = Module.Import;
const Run = Build.Step.Run;

const manifest: @import("src/app_manifest.zig") = @import("build.zig.zon");

// NOTE: user must provide their own embedded files; this is only required for
//  compilation, not runtime. see this source file for details.
const EMBED_MAP = @import("src/b_embed_map.zig");

// TODO: add tests
// TODO: add release build

comptime {
    const min_zig = std.SemanticVersion.parse(manifest.minimum_zig_version) catch unreachable;
    const cur_zig = builtin.zig_version;
    if (cur_zig.order(min_zig) == .lt) {
        const error_message = "Invalid Zig version ({f}). Please use {f} or higher.\n";
        @compileError(std.fmt.comptimePrint(error_message, .{ cur_zig, min_zig }));
    }
}

pub fn build(b: *std.Build) void {
    const opts: GlobalOptions = .Init(b);

    const ggbx = bin_ggbx(b, &opts);
    step_ggbx(b, ggbx, &opts);
    step_ggbx_run(b, ggbx);

    step_all_tests(b, &opts);

    step_clean(b);
}

//------------------------------------------------------------------------------

fn bin_ggbx(b: *Build, opts: *const GlobalOptions) *StepCompile {
    const bin = b.addExecutable(.{
        .name = "ggbx",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            //.imports = imports, // []const Build.Module.Import
            .target = opts.Target,
            .optimize = opts.Optimize,
            .strip = opts.Strip,
        }),
    });

    const module_opts = .{ .target = opts.Target, .optimize = opts.Optimize, .strip = opts.Strip };
    if (b.lazyDependency("sdl", module_opts)) |dep| {
        const sdl_lib = dep.artifact("SDL3");
        bin.root_module.linkLibrary(sdl_lib);
    }

    // TODO: verify boot rom checksums at compile time
    for (EMBED_MAP.ROM_MAP_BOOT) |asset|
        bin.root_module.addAnonymousImport(asset[0], .{ .root_source_file = b.path(asset[1]) });

    for (EMBED_MAP.ROM_MAP_GAME) |asset|
        bin.root_module.addAnonymousImport(asset[0], .{ .root_source_file = b.path(asset[1]) });

    return bin;
}

fn step_ggbx(
    b: *Build,
    bin: *StepCompile,
    opts: *const GlobalOptions,
) void {
    const step = b.step("ggbx", "Build the emulator");

    if (opts.NoBin) {
        step.dependOn(&bin.step);
    } else {
        const install = b.addInstallArtifact(bin, .{});
        step.dependOn(&install.step);
    }
}

fn step_ggbx_run(b: *Build, bin: *StepCompile) void {
    const step = b.step("ggbx-run", "Build and run the emulator");

    const command = b.addRunArtifact(bin);
    if (b.args) |args| command.addArgs(args);

    step.dependOn(&command.step);
}

//------------------------------------------------------------------------------
// TESTING

const TestDef = struct {
    name: []const u8,
    desc: []const u8,
    entry: []const u8,
    imports: []const ModuleImport,
};

fn step_single_test(b: *Build, opts: *const GlobalOptions, testdef: TestDef) *Step {
    const step = b.step(testdef.name, testdef.desc);

    const compile = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path(testdef.entry),
            .imports = testdef.imports,
            .target = opts.Target,
            .optimize = opts.Optimize,
        }),
    });

    if (opts.NoRun) {
        step.dependOn(&compile.step);
    } else {
        const run = b.addRunArtifact(compile);
        step.dependOn(&run.step);
    }

    return step;
}

fn step_all_tests(b: *Build, opts: *const GlobalOptions) void {
    const step = b.step("test", "Run all tests");

    _ = step_test_build_singlestep_bin(b, opts);

    const singlestep_imports = EMBED_MAP.make_embed_modules(b, &EMBED_MAP.TEST_MAP_SINGLESTEP);
    const step_singlestep = step_single_test(b, opts, .{
        .name = "test-singlestep",
        .desc = "Run SingleStep test suite",
        .entry = "src/gb_test_singlestep.zig",
        .imports = singlestep_imports,
    });
    b.path(EMBED_MAP.TEST_MAP_SINGLESTEP_BIN_PATH).addStepDependencies(step_singlestep);
    step.dependOn(step_singlestep);

    const step_gb = step_single_test(b, opts, .{
        .name = "test-gb",
        .desc = "Run game boy core tests",
        .entry = "src/gb.zig",
        .imports = &.{},
    });
    step.dependOn(step_gb);

    //const step_app = step_single_test(b, opts, .{
    //    .name = "test-app",
    //    .desc = "Run app tests",
    //    .entry = "src/main.zig",
    //    .imports = &.{},
    //});
    //step.dependOn(step_app);
}

/// returns the run step of the file generator, not the custom build step
fn step_test_build_singlestep_bin(b: *Build, opts: *const GlobalOptions) *Step {
    const step = b.step(
        "test-singlestep-makebin",
        "generate compressed singlestep tests binary file",
    );

    const tool = b.addExecutable(.{ .name = "singlestep_bin_builder", .root_module = b.createModule(.{
        .root_source_file = b.path("src/gb_test_singlestep.zig"),
        .target = opts.Target,
        .optimize = opts.Optimize,
    }) });

    const run = b.addRunArtifact(tool);
    run.addArg("--src-dir");
    run.addDirectoryArg(b.path(EMBED_MAP.TEST_MAP_SINGLESTEP_SRC_PATH));
    run.addArg("--dst-bin");
    run.addFileArg(b.path(EMBED_MAP.TEST_MAP_SINGLESTEP_BIN_PATH));

    step.dependOn(&run.step);
    return &run.step;
}

//------------------------------------------------------------------------------
// CLEANUP / BUILD UTIL

fn step_clean(b: *Build) void {
    const step = b.step("clean", "Remove build system artifacts");

    step.dependOn(&b.addRemoveDirTree(.{ .cwd_relative = b.install_path }).step);

    if (builtin.os.tag != .windows) {
        step.dependOn(&b.addRemoveDirTree(.{ .cwd_relative = ".zig-cache" }).step);
    } else {
        step.makeFn = CleanWindows;
    }
}

fn CleanWindows(_: *Step, _: StepMakeOptions) anyerror!void {
    // Windows locks `.zig-cache` during build, so we have to clean it outside the build system
    std.log.err("Cannot remove `.zig-cache` during build process on Windows. Run `./clean.bat`", .{});
}

// GLOBAL OPTIONS

/// Common options for this build script
const GlobalOptions = struct {
    Target: ResolvedTarget,
    Optimize: OptimizeMode,
    NoBin: bool,
    NoRun: bool,
    Strip: bool,

    pub fn Init(b: *Build) GlobalOptions {
        return .{
            .Target = b.standardTargetOptions(.{}),
            .Optimize = b.standardOptimizeOption(.{}),
            .NoBin = b.option(bool, "no-bin", "skip emitting binary") orelse false,
            .NoRun = b.option(bool, "no-run", "skip running tests") orelse false,
            .Strip = b.option(bool, "strip", "strip the binary") orelse false,
        };
    }
};
