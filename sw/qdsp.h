/* qdsp.h - the DSP instructions of QDSP as inline functions. The list with the exact results is in
   rtl/qdsp_pkg.sv. Accumulators, pointers and the flag are state that the compiler does not know:
   every function is volatile, so the order in the source is the order in the program.
   Packed values: low half = lane 0 or real part, high half = lane 1 or imaginary part. */
#ifndef QDSP_H
#define QDSP_H
#include <stdint.h>
#define QD_R(name, op, f3, f7) \
  static inline int32_t name(int32_t a, int32_t b) { int32_t r; __asm__ volatile(".insn r " #op ", " #f3 ", " #f7 ", %0, %1, %2" : "=r"(r) : "r"(a), "r"(b)); return r; }
/* 32-bit accumulator with saturation (the first QDSP had these) */
QD_R(q_mac, 0x0b, 0, 0)      QD_R(q_padd16, 0x0b, 3, 0)  QD_R(q_cmulr, 0x0b, 6, 0)   QD_R(q_cmuli, 0x0b, 7, 0)
QD_R(q_acs, 0x2b, 0, 0)
static inline int32_t q_rdacc(void) { int32_t r; __asm__ volatile(".insn r 0x0b, 1, 0, %0, x0, x0" : "=r"(r)); return r; }
static inline int32_t q_rdsat(void) { int32_t r; __asm__ volatile(".insn r 0x0b, 4, 0, %0, x0, x0" : "=r"(r)); return r; }
static inline void    q_clr(void)   { __asm__ volatile(".insn r 0x0b, 2, 0, x0, x0, x0"); }
static inline int32_t q_setacc(int32_t a) { int32_t r; __asm__ volatile(".insn r 0x0b, 5, 0, %0, %1, x0" : "=r"(r) : "r"(a)); return r; }
/* packed 16-bit and 32-bit arithmetic */
QD_R(q_psub16, 0x0b, 0, 1)   QD_R(q_paddh16, 0x0b, 1, 1) QD_R(q_psubh16, 0x0b, 2, 1) QD_R(q_paddjh16, 0x0b, 3, 1)
QD_R(q_psubjh16, 0x0b, 4, 1) QD_R(q_pmin16, 0x0b, 5, 1)  QD_R(q_pmax16, 0x0b, 6, 1)
QD_R(q_packll, 0x0b, 0, 2)   QD_R(q_packhh, 0x0b, 1, 2)  QD_R(q_packlh, 0x0b, 2, 2)  QD_R(q_packhl, 0x0b, 3, 2)
QD_R(q_min, 0x0b, 4, 2)      QD_R(q_max, 0x0b, 5, 2)     QD_R(q_add, 0x0b, 0, 3)     QD_R(q_sub, 0x0b, 1, 3)
QD_R(q_pmulq15, 0x0b, 0, 4)  QD_R(q_cmulq15, 0x0b, 1, 4) QD_R(q_cmulcq15, 0x0b, 2, 4) QD_R(q_mulq31, 0x0b, 3, 4)
QD_R(q_acs2, 0x2b, 0, 1)
#define q_clip(a, n)  ({ int32_t r_; __asm__ volatile(".insn r 0x0b, 2, 3, %0, %1, x%2" : "=r"(r_) : "r"(a), "i"(n)); r_; })
#define q_clipu(a, n) ({ int32_t r_; __asm__ volatile(".insn r 0x0b, 3, 3, %0, %1, x%2" : "=r"(r_) : "r"(a), "i"(n)); r_; })
/* 64-bit accumulators A0, A1. op: QD_MACD ... ; k: accumulator; clr: start from zero */
enum { QD_MACD, QD_MSUD, QD_MACDS, QD_MACX, QD_MACXS, QD_MACW, QD_CMAC, QD_CMACC };
#define qa_mac(op, k, clr, a, b) __asm__ volatile(".insn r 0x7b, %0, %1, x0, %2, %3" :: "i"(op), "i"((k) | (clr) << 1), "r"(a), "r"(b))
/* the same and a load: returns the word at pointer p, p += 4 */
#define qa_mac_lp(op, k, clr, a, b, p) ({ int32_t r_; __asm__ volatile(".insn r 0x7b, %1, %2, %0, %3, %4" : "=r"(r_) : "i"(op), "i"((k) | (clr) << 1 | 4 | (p) << 3), "r"(a), "r"(b)); r_; })
/* A[k] >> n; mode: 0 low word, QD_S32 / QD_S16 saturated, + QD_RND rounded */
enum { QD_RND = 2, QD_S32 = 4, QD_S16 = 8 };
#define qa_read(k, n, mode) ({ int32_t r_; __asm__ volatile(".insn r 0x2b, 1, %1, %0, x0, x%2" : "=r"(r_) : "i"((k) | (mode) | ((n) >> 5) << 4), "i"((n) & 31)); r_; })
/* state registers: 0 acc32, 1 flag, 2..5 A0, A1, 6 V0, 7 V1, 8..11 pointers, 12 loop start, 13 last instruction, 14 passes */
#define q_rdstate(i)    ({ int32_t r_; __asm__ volatile(".insn r 0x2b, 2, 0, %0, x0, x%1" : "=r"(r_) : "i"(i)); r_; })
#define q_wrstate(i, v) __asm__ volatile(".insn r 0x2b, 3, 0, x0, %0, x%1" :: "r"(v), "i"(i))
#define q_setptr(p, v)  q_wrstate(8 + (p), v)
/* loads and stores through a pointer, then p += step (constant, or a register in the r forms) */
#define q_lpw(p, step)     ({ int32_t r_; __asm__ volatile(".insn i 0x5b, 0, %0, x%1, %2" : "=r"(r_) : "i"(p), "i"(step) : "memory"); r_; })
#define q_lph(p, step)     ({ int32_t r_; __asm__ volatile(".insn i 0x5b, 1, %0, x%1, %2" : "=r"(r_) : "i"(p), "i"(step) : "memory"); r_; })
#define q_lpwr(p, step)    ({ int32_t r_; __asm__ volatile(".insn r 0x5b, 2, 0, %0, x%1, %2" : "=r"(r_) : "i"(p), "r"(step) : "memory"); r_; })
#define q_spw(p, v, step)  __asm__ volatile(".insn s 0x5b, 4, %0, %2(x%1)" :: "r"(v), "i"(p), "i"(step) : "memory")
#define q_sph(p, v, step)  __asm__ volatile(".insn s 0x5b, 5, %0, %2(x%1)" :: "r"(v), "i"(p), "i"(step) : "memory")
#define q_spwr(p, v, step) __asm__ volatile(".insn r 0x5b, 6, 0, x%1, %2, %0" :: "r"(v), "i"(p), "r"(step) : "memory")
#endif
