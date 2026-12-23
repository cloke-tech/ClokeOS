//! Übersetzt einen arm64-Basisblock mit stela-compiler nach x86_64; alles Weitere (Cache, Ausführung) macht ucstela.c.
#![no_std]
extern crate alloc;
#[allow(dead_code, unused_imports)]
mod floating; // aus stela-engine, von build-stela.sh hineingelegt
use core::alloc::{GlobalAlloc, Layout};
use stela_compiler::block::{BlockProfile, Features};
use stela_compiler::{GuestAddress, Options, TargetCpu, compile};

/// TargetCpu::detect() gibt es nur mit std; hier dieselben CPUID-Bits (ohne AVX-512).
fn host_cpu() -> TargetCpu {
    use core::arch::x86_64::{__cpuid, __cpuid_count, _xgetbv};
    let (l1, l7, ext) = (__cpuid(1), __cpuid_count(7, 0), __cpuid(0x8000_0001));
    let bit = |r: u32, b: u32| r & (1 << b) != 0;
    let mut t = if bit(l1.ecx, 20) { TargetCpu::Sse42 } else if bit(l1.ecx, 19) { TargetCpu::Sse41 } else if bit(l1.ecx, 9) { TargetCpu::Ssse3 } else { TargetCpu::Baseline };
    // SAFETY: XGETBV ist mit gesetztem OSXSAVE (Bit 27) erlaubt.
    let avx = bit(l1.ecx, 28) && bit(l1.ecx, 27) && unsafe { _xgetbv(0) } & 6 == 6;
    if bit(l1.ecx, 1) { t = t.with_pclmulqdq(); }
    if bit(l1.ecx, 23) { t = t.with_popcnt(); }
    if bit(l1.ecx, 25) { t = t.with_aes(); }
    if bit(l7.ebx, 29) { t = t.with_sha(); }
    if bit(l1.edx, 8) { t = t.with_cx8(); }
    if bit(l1.ecx, 13) { t = t.with_cx16(); }
    if bit(l1.ecx, 22) { t = t.with_movbe(); }
    if bit(ext.ecx, 5) { t = t.with_lzcnt(); }
    if avx {
        t = t.with_atomic_load16();
        if bit(l1.ecx, 12) { t = t.with_fma(); }
        if bit(l1.ecx, 29) { t = t.with_f16c(); }
        if bit(l7.ebx, 5) { t = t.with_avx2(); }
        if bit(l7.ebx, 3) { t = t.with_bmi1(); }
        if bit(l7.ebx, 8) { t = t.with_bmi2(); }
    }
    // ldapr/ldapur (Swift nutzt sie überall): ohne AVX verlangt Stela LineAtomic und lehnt die Befehle sonst ab. Intel sichert es zu, Apples
    // Kerne unter Rosetta auch. Alten CPUs ohne AVX genügt es hier ebenso: a64run lässt nie zwei Gast-Threads zugleich rechnen, ein
    // zerrissener Wert wäre nur bei unausgerichteten Zugriffen auf Speicher sichtbar, den ein anderer Prozess gerade schreibt.
    let vendor = __cpuid(0);
    if !avx || vendor.ebx == u32::from_le_bytes(*b"Genu") || vendor.ebx == u32::from_le_bytes(*b"Virt") { t = t.with_line_atomic(); }
    t
}

unsafe extern "C" {
    fn posix_memalign(out: *mut *mut u8, align: usize, size: usize) -> i32;
    fn free(p: *mut u8);
    fn abort() -> !;
}
struct Malloc;
unsafe impl GlobalAlloc for Malloc {
    unsafe fn alloc(&self, l: Layout) -> *mut u8 {
        let mut p = core::ptr::null_mut();
        // SAFETY: Ausrichtung mindestens Zeigergröße, wie posix_memalign sie verlangt.
        if unsafe { posix_memalign(&mut p, l.align().max(16), l.size()) } != 0 {
            return core::ptr::null_mut();
        }
        p
    }
    unsafe fn dealloc(&self, p: *mut u8, _: Layout) {
        // SAFETY: stammt aus posix_memalign.
        unsafe { free(p) }
    }
}
#[global_allocator]
static HEAP: Malloc = Malloc;

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    // SAFETY: beendet nur den Prozess.
    unsafe { abort() }
}
#[unsafe(no_mangle)]
pub extern "C" fn rust_eh_personality() {}

#[repr(C)]
pub struct Result_ {
    code_len: u32,
    source_bytes: u32,
    error_at: u64,
    /// Fehlertext (nullterminiert), für die Meldung bei nicht ausführbaren Befehlen
    message: [u8; 160],
}

impl core::fmt::Write for Result_ {
    fn write_str(&mut self, s: &str) -> core::fmt::Result {
        let start = self.message.iter().position(|&c| c == 0).unwrap_or(159);
        for (d, c) in self.message[start..159].iter_mut().zip(s.bytes()) {
            *d = c;
        }
        Ok(())
    }
}

/// 0 = übersetzt; 1 = abgelehnt (error_at = Adresse des Befehls); 2 = Ausgabepuffer zu klein.
/// `map` bekommt je Gastbefehl den Anfang seines x86-Codes (für die Fehleradresse bei Speicherzugriffsfehlern).
///
/// # Safety
/// src/out/map müssen für len/cap/len/4 Einträge gültig sein.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn stela_translate(
    src: *const u8,
    len: usize,
    pc: u64,
    out: *mut u8,
    cap: usize,
    map: *mut u32,
    res: *mut Result_,
) -> i32 {
    static mut CPU: Option<TargetCpu> = None;
    // SAFETY: Aufrufer serialisiert (a64run hält beim Übersetzen seine globale Sperre).
    let cpu = unsafe { *(*core::ptr::addr_of_mut!(CPU)).get_or_insert_with(host_cpu) };
    let profile = BlockProfile::new(
        Features::POINTER_AUTHENTICATION
            .union(Features::CLOCK)
            .union(Features::THREAD_REGISTERS)
            .union(Features::AMX),
    );
    // SAFETY: Vertrag des Aufrufers.
    let source = unsafe { core::slice::from_raw_parts(src, len) };
    // SAFETY: Vertrag des Aufrufers.
    let r = unsafe { &mut *res };
    match compile(source, GuestAddress(pc), &Options::new(profile, cpu)) {
        Ok(b) => {
            let code = &b.native.x86_64_code;
            if code.len() > cap {
                return 2;
            }
            // SAFETY: Größe oben geprüft; map hat len/4 Plätze.
            unsafe {
                core::ptr::copy_nonoverlapping(code.as_ptr(), out, code.len());
                for i in 0..b.source_bytes / 4 {
                    let a = pc + 4 * i as u64;
                    let off = b.native.source_map.iter().find(|e| e.0.0 == a).map(|e| e.1 as u32);
                    *map.add(i) = off.unwrap_or(if i == 0 { 0 } else { *map.add(i - 1) });
                }
            }
            r.code_len = code.len() as u32;
            r.source_bytes = b.source_bytes as u32;
            0
        }
        Err(e) => {
            r.message = [0; 160];
            let _ = core::fmt::Write::write_fmt(r, format_args!("{e}"));
            r.error_at = e.instruction.map(|i| i.address.0).unwrap_or(pc);
            1
        }
    }
}

/// Führt den Gleitkomma-/NEON-Befehl `word` auf dem Gastzustand aus (FPSR-Flags, Rundung und Sonderfälle genau).
/// 0 = ausgeführt, 1 = Ausnahme mit gesetztem FPCR-Trap, -1 = kein solcher Befehl.
///
/// # Safety
/// `state` zeigt auf einen GuestState.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn stela_numeric(state: *mut stela_compiler::GuestState, word: u32) -> i32 {
    let Some(Ok(op)) = stela_compiler::aarch64::FloatingPointOperation::decode(word) else {
        return -1;
    };
    // SAFETY: Vertrag des Aufrufers.
    let state = unsafe { &mut *state };
    let trapping = state.fpcr & stela_compiler::aarch64::floating::FPCR_EXCEPTION_ENABLE_MASK != 0;
    let done = if trapping { floating::execute(state, &op).is_ok() } else { floating::complete(state, &op).is_ok() };
    i32::from(!done)
}
