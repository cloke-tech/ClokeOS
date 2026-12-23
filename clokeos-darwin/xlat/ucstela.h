// ucstela.h – der Ausschnitt der Unicorn-Schnittstelle, den a64run benutzt, auf Stelas Übersetzer (ucstela.c, -DA64_STELA).
// So bleibt die Darwin-Systemaufruf-Schicht in a64run.c für beide Kerne dieselbe. Gastadressen sind Host-Adressen.
#ifndef UCSTELA_H
#define UCSTELA_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct uc_struct uc_engine;
typedef int uc_err;
typedef int uc_mem_type;
typedef size_t uc_hook;
typedef struct uc_arm64_cp_reg { uint32_t crn, crm, op0, op1, op2; uint64_t val; } uc_arm64_cp_reg;

enum { UC_ERR_OK, UC_ERR_NOMEM, UC_ERR_READ_UNMAPPED, UC_ERR_WRITE_UNMAPPED, UC_ERR_FETCH_UNMAPPED, UC_ERR_READ_PROT, UC_ERR_WRITE_PROT,
       UC_ERR_FETCH_PROT, UC_ERR_INSN_INVALID, UC_ERR_EXCEPTION };
enum { UC_ARCH_ARM64 = 2 };
enum { UC_MODE_ARM = 0 };
enum { UC_PROT_ALL = 7 };
enum { UC_HOOK_INTR = 1, UC_HOOK_CODE = 4, UC_HOOK_BLOCK = 8, UC_HOOK_MEM_UNMAPPED = 0x70 };
enum { UC_CPU_ARM64_A57, UC_CPU_ARM64_MAX };
enum {
	UC_ARM64_REG_X0 = 0, UC_ARM64_REG_X1, UC_ARM64_REG_X2, UC_ARM64_REG_X3, UC_ARM64_REG_X4, UC_ARM64_REG_X5, UC_ARM64_REG_X16 = 16,  // X0..X30 liegen hintereinander
	UC_ARM64_REG_X29 = 29, UC_ARM64_REG_X30 = 30,
	UC_ARM64_REG_SP, UC_ARM64_REG_PC, UC_ARM64_REG_NZCV, UC_ARM64_REG_TPIDRRO_EL0, UC_ARM64_REG_CPACR_EL1,
	UC_ARM64_REG_Q0 = 64,          // Q0..Q31
};

uc_err uc_open(int arch, int mode, uc_engine **out);
uc_err uc_close(uc_engine *u);
static inline uc_err uc_ctl_set_cpu_model(uc_engine *u, int m) { (void)u; (void)m; return UC_ERR_OK; }
uc_err uc_reg_read(uc_engine *u, int reg, void *value);
uc_err uc_reg_write(uc_engine *u, int reg, const void *value);
uc_err uc_mem_read(uc_engine *u, uint64_t addr, void *buf, size_t n);
uc_err uc_mem_write(uc_engine *u, uint64_t addr, const void *buf, size_t n);
uc_err uc_mem_map_ptr(uc_engine *u, uint64_t addr, uint64_t size, uint32_t perms, void *ptr);
uc_err uc_mem_unmap(uc_engine *u, uint64_t addr, uint64_t size);
uc_err uc_hook_add(uc_engine *u, uc_hook *h, int type, void *cb, void *user, uint64_t begin, uint64_t end, ...);
uc_err uc_emu_start(uc_engine *u, uint64_t begin, uint64_t until, uint64_t timeout, size_t count);
uc_err uc_emu_stop(uc_engine *u);
const char *uc_strerror(uc_err e);
// Gastspeicher an genau dieser Adresse anlegen (statt irgendwo wie bei Unicorn); 0 = belegt
void *stela_guest_map(uint64_t addr, uint64_t size);
extern volatile int *stela_stop;   // Halt-Merker im Übersetzungsspeicher (ucstela.c)
#endif
