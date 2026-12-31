// Fehlende C-Symbole: clokeos-ipa bindet, was ClokeOS nicht hat, schwach (Adresse 0). Hier bekommen diese Stellen vor dem Start
// des Programms einen Ersatz, statt beim Aufruf abzustürzen: Funktionen melden sich einmal auf stderr und liefern 0, Daten sind
// eine Zeichenkette mit dem eigenen Namen (fast alle fehlenden Daten sind NSString-Schlüssel). Klassen bleiben nil.
#import <Foundation/Foundation.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach-o/fixup-chains.h>
#include <mach/mach.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <fcntl.h>
#define MAX 512
__attribute__((used)) const char *uk_miss_name[MAX]; static int g_n; static uint8_t g_said[MAX];
__attribute__((used)) void uk_miss(unsigned long i) { if (i < MAX && !g_said[i]) { g_said[i] = 1; fprintf(stderr, "[clokeos-ios] fehlende Funktion: %s\n", uk_miss_name[i]); } }
extern char uk_miss_pool[];
#ifdef __arm64__
#define STEP 8
__asm__(".text\n.p2align 2\n.globl _uk_miss_pool\n.private_extern _uk_miss_pool\n_uk_miss_pool:\n.set n, 0\n.rept 512\n movz w0, #n\n b 1f\n.set n, n+1\n.endr\n"
        "1: stp x29, x30, [sp, #-16]!\n mov x29, sp\n bl _uk_miss\n mov x0, #0\n mov x1, #0\n movi d0, #0\n movi d1, #0\n movi d2, #0\n movi d3, #0\n ldp x29, x30, [sp], #16\n ret\n");
#else
#define STEP 10
__asm__(".text\n.p2align 4\n.globl _uk_miss_pool\n.private_extern _uk_miss_pool\n_uk_miss_pool:\n.set n, 0\n.rept 512\n .byte 0xbf\n .long n\n .byte 0xe9\n .long 1f-.-4\n.set n, n+1\n.endr\n"
        "1: subq $8, %rsp\n call _uk_miss\n xorl %eax, %eax\n xorl %edx, %edx\n xorps %xmm0, %xmm0\n xorps %xmm1, %xmm1\n addq $8, %rsp\n ret\n");
#endif

static NSMutableSet *g_funcs; static NSMutableDictionary<NSString *, NSValue *> *g_done;
static void *stand_in(const char *name) {   // name mit führendem Unterstrich
    if (!strncmp(name, "_OBJC_", 6) || !strncmp(name, "_$s", 3)) return NULL;
    NSString *k = @(name); NSValue *v = g_done[k]; if (v) return v.pointerValue;
    void *p;
    if ([g_funcs containsObject:k]) { if (g_n >= MAX) return NULL; uk_miss_name[g_n] = strdup(name + 1); p = uk_miss_pool + STEP * g_n++; }
    else { void **slot = calloc(4, sizeof *slot); slot[0] = (void *)CFBridgingRetain(@(name + 1)); p = slot; if (!strstr(name, "swift_FORCE_LOAD_$_")) fprintf(stderr, "[clokeos-ios] fehlende Konstante: %s\n", name + 1); }
    g_done[k] = [NSValue valueWithPointer:p]; return p;
}
static void put(uint64_t *slot, const char *name) {
    if (*slot) return; void *p = stand_in(name); if (!p) return;
    vm_address_t a = (vm_address_t)slot & ~(vm_address_t)(vm_page_size - 1);
    if (vm_protect(mach_task_self(), a, vm_page_size, false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)) return;
    *slot = (uint64_t)p;
}
static uint64_t uleb(const uint8_t **p) { uint64_t r = 0; int s = 0; uint8_t b; do { b = *(*p)++; if (s < 64) r |= (uint64_t)(b & 127) << s; s += 7; } while (b & 128); return r; }

static void image(const struct mach_header_64 *mh, intptr_t slide, const char *path) {
    int fd = open(path, O_RDONLY); struct stat st; if (fd < 0) return;
    const uint8_t *f = fstat(fd, &st) ? MAP_FAILED : mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0); close(fd); if (f == MAP_FAILED) return;
    const struct mach_header_64 *h = (const void *)f; if (st.st_size < 4096 || h->magic != MH_MAGIC_64) { munmap((void *)f, (size_t)st.st_size); return; }
    const struct segment_command_64 *seg[32]; int nseg = 0; const struct symtab_command *sy = NULL; const struct dysymtab_command *dy = NULL; const struct dyld_info_command *di = NULL; const struct linkedit_data_command *cf = NULL;
    const struct load_command *lc = (const void *)(h + 1);
    for (uint32_t i = 0; i < h->ncmds; i++, lc = (const void *)((const char *)lc + lc->cmdsize)) {
        if (lc->cmd == LC_SEGMENT_64 && nseg < 32) seg[nseg++] = (const void *)lc;
        else if (lc->cmd == LC_SYMTAB) sy = (const void *)lc; else if (lc->cmd == LC_DYSYMTAB) dy = (const void *)lc;
        else if (lc->cmd == LC_DYLD_INFO || lc->cmd == LC_DYLD_INFO_ONLY) di = (const void *)lc; else if (lc->cmd == LC_DYLD_CHAINED_FIXUPS) cf = (const void *)lc;
    }
    g_funcs = [NSMutableSet set];   // was über __stubs aufgerufen wird, ist eine Funktion
    if (sy && dy) for (int i = 0; i < nseg; i++) { const struct section_64 *sc = (const void *)(seg[i] + 1); for (uint32_t k = 0; k < seg[i]->nsects; k++) {
        if ((sc[k].flags & SECTION_TYPE) != S_SYMBOL_STUBS || !sc[k].reserved2) continue; const uint32_t *ind = (const void *)(f + dy->indirectsymoff); const struct nlist_64 *nl = (const void *)(f + sy->symoff);
        for (uint64_t q = 0; q < sc[k].size / sc[k].reserved2; q++) { uint32_t x = ind[sc[k].reserved1 + q]; if (x < sy->nsyms) [g_funcs addObject:@((const char *)f + sy->stroff + nl[x].n_un.n_strx)]; } } }
    if (cf) {
        const struct dyld_chained_fixups_header *ch = (const void *)(f + cf->dataoff); const char *names = (const char *)ch + ch->symbols_offset; const struct dyld_chained_starts_in_image *si = (const void *)((const char *)ch + ch->starts_offset);
        for (uint32_t s = 0; s < si->seg_count && (int)s < nseg; s++) { if (!si->seg_info_offset[s]) continue; const struct dyld_chained_starts_in_segment *ss = (const void *)((const char *)si + si->seg_info_offset[s]);
            if (ss->pointer_format != DYLD_CHAINED_PTR_64 && ss->pointer_format != DYLD_CHAINED_PTR_64_OFFSET) continue;
            for (uint32_t pg = 0; pg < ss->page_count; pg++) { uint16_t o = ss->page_start[pg]; if (o == DYLD_CHAINED_PTR_START_NONE || (o & DYLD_CHAINED_PTR_START_MULTI)) continue; uint64_t at = (uint64_t)pg * ss->page_size + o;
                for (;;) { uint64_t v = *(const uint64_t *)(f + seg[s]->fileoff + at); uint32_t next = (v >> 51) & 0xfff;
                    if (v >> 63) { uint32_t n = v & 0xffffff, add = (v >> 24) & 0xff, so = 0; bool weak = false; const char *im = (const char *)ch + ch->imports_offset;
                        if (n < ch->imports_count) { if (ch->imports_format == DYLD_CHAINED_IMPORT_ADDEND64) { const struct dyld_chained_import_addend64 *x = (const void *)im; so = (uint32_t)x[n].name_offset; weak = x[n].weak_import; } else if (ch->imports_format == DYLD_CHAINED_IMPORT_ADDEND) { const struct dyld_chained_import_addend *x = (const void *)im; so = x[n].name_offset; weak = x[n].weak_import; } else { const struct dyld_chained_import *x = (const void *)im; so = x[n].name_offset; weak = x[n].weak_import; }
                            if (weak && !add) put((uint64_t *)(seg[s]->vmaddr + (uint64_t)slide + at), names + so); } }
                    if (!next) break; at += next * 4; } } }
    } else if (di) for (int pass = 0; pass < 2; pass++) {
        const uint8_t *p = f + (pass ? di->lazy_bind_off : di->bind_off), *e = p + (pass ? di->lazy_bind_size : di->bind_size); const char *name = ""; bool weak = false; uint64_t at = 0; int s = 0;
#define DO if (weak && s < nseg) put((uint64_t *)(seg[s]->vmaddr + (uint64_t)slide + at), name)
        while (p < e) { uint8_t b = *p++, im = b & 15; switch (b & 0xf0) {
            case BIND_OPCODE_SET_DYLIB_ORDINAL_ULEB: uleb(&p); break;
            case BIND_OPCODE_SET_SYMBOL_TRAILING_FLAGS_IMM: name = (const char *)p; p += strlen(name) + 1; weak = im & BIND_SYMBOL_FLAGS_WEAK_IMPORT; break;
            case BIND_OPCODE_SET_ADDEND_SLEB: uleb(&p); break;
            case BIND_OPCODE_SET_SEGMENT_AND_OFFSET_ULEB: s = im; at = uleb(&p); break; case BIND_OPCODE_ADD_ADDR_ULEB: at += uleb(&p); break;
            case BIND_OPCODE_DO_BIND: DO; at += 8; break; case BIND_OPCODE_DO_BIND_ADD_ADDR_ULEB: DO; at += 8 + uleb(&p); break; case BIND_OPCODE_DO_BIND_ADD_ADDR_IMM_SCALED: DO; at += 8 + im * 8u; break;
            case BIND_OPCODE_DO_BIND_ULEB_TIMES_SKIPPING_ULEB: { uint64_t n = uleb(&p), sk = uleb(&p); while (n--) { DO; at += 8 + sk; } break; } } }
    }
    munmap((void *)f, (size_t)st.st_size);
}
extern void clk_own_restore(void);   // ios/QuartzCore/CLKOwn.m
__attribute__((constructor(101))) static void uk_bind(void) { @autoreleasepool {
    clk_own_restore();
    g_done = [NSMutableDictionary dictionary]; const char *me = _dyld_get_image_name(0); if (!me) return; const char *sl = strrchr(me, '/'); size_t n = sl ? (size_t)(sl - me) + 1 : 0;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) { const char *p = _dyld_get_image_name(i); if (p && !strncmp(p, me, n)) image((const void *)_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i), p); }
    g_funcs = nil; } }
