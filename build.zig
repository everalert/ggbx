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

const manifest: @import("src/app_manifest.zig") = @import("build.zig.zon");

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

    step_clean(b);
}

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

    //const module_opts = .{ .target = opts.Target, .optimize = opts.Optimize, .strip = opts.Strip };
    //if (b.lazyDependency("sdl", module_opts)) |dep| {
    //    const sdl_lib = dep.artifact("SDL3");
    //    bin.root_module.linkLibrary(sdl_lib);
    //}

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
    Strip: bool,

    pub fn Init(b: *Build) GlobalOptions {
        return .{
            .Target = b.standardTargetOptions(.{}),
            .Optimize = b.standardOptimizeOption(.{}),
            .NoBin = b.option(bool, "no-bin", "skip emitting binary") orelse false,
            .Strip = b.option(bool, "strip", "strip the binary") orelse false,
        };
    }
};
