const Addr = @This();

const std = @import("std");

pub const BOOT: u16 = 0x0000;
pub const BOOT_END: u16 = 0x00FF;
pub const ENTRY: u16 = 0x0100;

// ROM
pub const ROM0: u16 = 0x0000;
pub const ROM1: u16 = 0x4000;
pub const ROM0_END: u16 = 0x3FFF;
pub const ROM1_END: u16 = 0x7FFF;
pub const ROM0A: u16 = 0x0000;
pub const ROM0B: u16 = 0x2000;
pub const ROM0AA: u16 = 0x0000;
pub const ROM0BA: u16 = 0x2000;
pub const ROM0BB: u16 = 0x3000;
pub const ROM1A: u16 = 0x4000;
pub const ROM1B: u16 = 0x6000;
pub const ROM0A_END: u16 = 0x1FFF;
pub const ROM0B_END: u16 = 0x3FFF;
pub const ROM0AA_END: u16 = 0x1FFF;
pub const ROM0BA_END: u16 = 0x2FFF;
pub const ROM0BB_END: u16 = 0x3FFF;
pub const ROM1A_END: u16 = 0x5FFF;
pub const ROM1B_END: u16 = 0x7FFF;

// RAM
pub const VRAM: u16 = 0x8000;
pub const CRAM: u16 = 0xA000; // cart ram
pub const WRAM0: u16 = 0xC000;
pub const WRAM1: u16 = 0xD000;
pub const ERAM: u16 = 0xE000;
pub const OAM: u16 = 0xFE00;
pub const VRAM_END: u16 = 0x9FFF;
pub const CRAM_END: u16 = 0xBFFF; // cart ram
pub const WRAM0_END: u16 = 0xCFFF;
pub const WRAM1_END: u16 = 0xDFFF;
pub const ERAM_END: u16 = 0xFDFF;
pub const OAM_END: u16 = 0xFE9F;

// Joypad
pub const JOYP: u16 = 0xFF00;

// Serial
pub const SB: u16 = 0xFF01;
pub const SC: u16 = 0xFF02;

// Timer
pub const DIV: u16 = 0xFF04;
pub const TIMA: u16 = 0xFF05;
pub const TMA: u16 = 0xFF06;
pub const TAC: u16 = 0xFF07;

// Interrupt Flags
pub const IF: u16 = 0xFF0F;

// APU
pub const NR10: u16 = 0xFF10;
pub const NR11: u16 = 0xFF11;
pub const NR12: u16 = 0xFF12;
pub const NR13: u16 = 0xFF13;
pub const NR14: u16 = 0xFF14;
pub const NR20: u16 = 0xFF15;
pub const NR21: u16 = 0xFF16;
pub const NR22: u16 = 0xFF17;
pub const NR23: u16 = 0xFF18;
pub const NR24: u16 = 0xFF19;
pub const NR30: u16 = 0xFF1A;
pub const NR31: u16 = 0xFF1B;
pub const NR32: u16 = 0xFF1C;
pub const NR33: u16 = 0xFF1D;
pub const NR34: u16 = 0xFF1E;
pub const NR40: u16 = 0xFF1F;
pub const NR41: u16 = 0xFF20;
pub const NR42: u16 = 0xFF21;
pub const NR43: u16 = 0xFF22;
pub const NR44: u16 = 0xFF23;
pub const NR50: u16 = 0xFF24;
pub const NR51: u16 = 0xFF25;
pub const NR52: u16 = 0xFF26;
pub const WAVE: u16 = 0xFF30;
pub const WAVE_END: u16 = 0xFF3F;

// PPU
pub const LCDC: u16 = 0xFF40;
pub const STAT: u16 = 0xFF41;
pub const SCY: u16 = 0xFF42;
pub const SCX: u16 = 0xFF43;
pub const LY: u16 = 0xFF44;
pub const LYC: u16 = 0xFF45;
pub const DMA: u16 = 0xFF46; // OAM DMA
pub const BGP: u16 = 0xFF47;
pub const OBP0: u16 = 0xFF48;
pub const OBP1: u16 = 0xFF49;
pub const WY: u16 = 0xFF4A;
pub const WX: u16 = 0xFF4B;

// High RAM
pub const HRAM: u16 = 0xFF80;
pub const HRAM_END: u16 = 0xFFFE;

pub const IE: u16 = 0xFFFF;

test {
    std.testing.refAllDecls(Addr);
}
