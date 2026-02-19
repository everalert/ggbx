//! definition used for parsing build.zig.zon

const Dependency = struct {
    url: []const u8,
    hash: []const u8,
    lazy: bool = false,
};

name: enum { ggbx },
version: []const u8,
fingerprint: u64,
minimum_zig_version: []const u8,
dependencies: struct {
    sdl: Dependency,
    libgu: Dependency,
    zbench: Dependency,
},
paths: []const []const u8,
