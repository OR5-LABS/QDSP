/* The kernels with the DSP instructions. Inner loops are assembly: a hardware loop (LOOP) runs
   them without counter and branch, pointers move with the accesses, and a dual multiply-accumulate
   loads its next operand in the same cycle. Results are bit for bit those of kernels_c.c. */
#include "kernels.h"
#include "../../../../sw/qdsp.h"
/* names for the assembly below: rd, rs1, rs2, pointer, step */
__asm__(
  ".macro lpw rd, p, st\n .insn i 0x5b, 0, \\rd, x\\p, \\st\n.endm\n"
  ".macro lph rd, p, st\n .insn i 0x5b, 1, \\rd, x\\p, \\st\n.endm\n"
  ".macro lpwr rd, p, st\n .insn r 0x5b, 2, 0, \\rd, x\\p, \\st\n.endm\n"
  ".macro spw rs, p, st\n .insn s 0x5b, 4, \\rs, \\st(x\\p)\n.endm\n"
  ".macro sph rs, p, st\n .insn s 0x5b, 5, \\rs, \\st(x\\p)\n.endm\n"
  ".macro spwr rs, p, st\n .insn r 0x5b, 6, 0, x\\p, \\st, \\rs\n.endm\n"
  ".macro hwloop n, last\n .insn b 0x5b, 3, \\n, x0, \\last\n.endm\n"
  ".macro dsp f7, f3, rd, a, b\n .insn r 0x0b, \\f3, \\f7, \\rd, \\a, \\b\n.endm\n"
  ".macro mac op, k, clr, a, b\n .insn r 0x7b, \\op, \\k + 2 * \\clr, x0, \\a, \\b\n.endm\n"
  ".macro maclp op, k, rd, a, b, p\n .insn r 0x7b, \\op, \\k + 4 + 8 * \\p, \\rd, \\a, \\b\n.endm\n"
  ".macro rdacc rd, k, n, mode\n .insn r 0x2b, 1, \\k + \\mode, \\rd, x0, x\\n\n.endm\n"
  ".macro psub16 rd, a, b\n dsp 1, 0, \\rd, \\a, \\b\n.endm\n"
  ".macro paddh rd, a, b\n dsp 1, 1, \\rd, \\a, \\b\n.endm\n"
  ".macro psubh rd, a, b\n dsp 1, 2, \\rd, \\a, \\b\n.endm\n"
  ".macro paddjh rd, a, b\n dsp 1, 3, \\rd, \\a, \\b\n.endm\n"
  ".macro psubjh rd, a, b\n dsp 1, 4, \\rd, \\a, \\b\n.endm\n"
  ".macro pmin16 rd, a, b\n dsp 1, 5, \\rd, \\a, \\b\n.endm\n"
  ".macro pmax16 rd, a, b\n dsp 1, 6, \\rd, \\a, \\b\n.endm\n"
  ".macro packll rd, a, b\n dsp 2, 0, \\rd, \\a, \\b\n.endm\n"
  ".macro packlh rd, a, b\n dsp 2, 2, \\rd, \\a, \\b\n.endm\n"
  ".macro pmulq15 rd, a, b\n dsp 4, 0, \\rd, \\a, \\b\n.endm\n"
  ".macro cmulq15 rd, a, b\n dsp 4, 1, \\rd, \\a, \\b\n.endm\n");
#define ASM __asm__ volatile
#define BODY ".option push\n .option norvc\n .balign 4\n"        /* a 32-bit target at a word address costs no cycle */
#define END  ".option pop\n"
#define MACD "0"
#define CMACC "7"

/* two outputs per pass; the second sees the samples shifted by one: three instructions for four products */
void fir_q(const q15 *restrict x, const q15 *restrict hr, int taps, q15 *restrict y, int n) {
  q_setptr(2, y);
  for (const q15 *e = x + n; x < e; x += 2) {
    int32_t a, b, h, t, c = taps >> 2;
    q_setptr(0, x); q_setptr(1, hr); a = q_lpw(0, 4); h = q_lpw(1, 4); qa_mac(QD_CMAC, 0, 1, 0, 0);
    ASM(BODY "hwloop %[c], 1f\n"
      "maclp " MACD ", 0, %[b], %[a], %[h], 0\n packlh %[t], %[a], %[b]\n maclp " MACD ", 1, %[h], %[t], %[h], 1\n"
      "maclp " MACD ", 0, %[a], %[b], %[h], 0\n packlh %[t], %[b], %[a]\n 1: maclp " MACD ", 1, %[h], %[t], %[h], 1\n" END
      : [a]"+r"(a), [b]"=&r"(b), [h]"+r"(h), [t]"=&r"(t) : [c]"r"(c) : "memory");
    int32_t r0 = qa_read(0, 15, QD_S16 | QD_RND), r1 = qa_read(1, 15, QD_S16 | QD_RND);
    t = q_packll(r0, r1); q_spw(2, t, 4);
  }
}
/* packed history: p = {x[n-1], x[n]}, t = {y[n-1], x[n-2]}, w = {y[n-2], y[n-1]} */
void biquad_q(const q15 *restrict x, const q15 *restrict coef, int sections, q15 *restrict y, int n) {
  for (int s = 0; s < sections; s++, coef += 6) {
    int32_t c0 = ((const int32_t *)coef)[0], c1 = ((const int32_t *)coef)[1], c2 = ((const int32_t *)coef)[2], p, q, r, v, t = 0, w = 0, c = n >> 1;
    q_setptr(0, s ? y : x); q_setptr(1, y); v = q_lph(0, 2); p = q_packll(v, 0);
    ASM(BODY "hwloop %[c], 1f\n"
      "mac " MACD ", 0, 1, %[c0], %[p]\n mac " MACD ", 0, 0, %[c1], %[t]\n mac " MACD ", 0, 0, %[c2], %[w]\n lph %[v], 0, 2\n"
      "rdacc %[r], 0, 14, 10\n packll %[q], %[v], %[p]\n packll %[w], %[r], %[w]\n packlh %[t], %[p], %[w]\n sph %[r], 1, 2\n"
      "mac " MACD ", 0, 1, %[c0], %[q]\n mac " MACD ", 0, 0, %[c1], %[t]\n mac " MACD ", 0, 0, %[c2], %[w]\n lph %[v], 0, 2\n"
      "rdacc %[r], 0, 14, 10\n packll %[p], %[v], %[q]\n packll %[w], %[r], %[w]\n packlh %[t], %[q], %[w]\n 1: sph %[r], 1, 2\n" END
      : [p]"+r"(p), [q]"=&r"(q), [r]"=&r"(r), [v]"+r"(v), [t]"+r"(t), [w]"+r"(w) : [c]"r"(c), [c0]"r"(c0), [c1]"r"(c1), [c2]"r"(c2) : "memory");
  }
}
void biquad31_q(const q31 *restrict x, const q31 *restrict c, q31 gain, q31 *restrict y, int n) {
  int32_t b0 = c[0], b1 = c[1], b2 = c[2], a1 = c[3], a2 = c[4], x1 = 0, x2 = 0, y1 = 0, y2 = 0;
  q_setptr(0, x); q_setptr(1, y);
  for (int i = 0; i < n; i++) {
    int32_t v = q_lpw(0, 4);
    qa_mac(QD_MACW, 0, 1, b2, x2); qa_mac(QD_MACW, 0, 0, b0, v); qa_mac(QD_MACW, 0, 0, b1, x1);
    qa_mac(QD_MACW, 0, 0, a1, y1); qa_mac(QD_MACW, 0, 0, a2, y2);
    x2 = x1; x1 = v; y2 = y1; y1 = qa_read(0, 30, QD_S32 | QD_RND);
    q_spw(1, q_mulq31(y1, gain), 4);
  }
}
/* the same radix-4 butterflies as in plain C: 22 instructions, no waiting */
void fft256_q(c15 *restrict x, c15 *restrict out) {
  const int32_t *tw = (const int32_t *)fft_tw;
  int32_t a, b, c, d, t0, t1, t2, t3;
  for (int s = 64; s > 1; s >>= 2) {
    int32_t fw = 4 * s, bk = 4 - 12 * s, n = s;
    for (c15 *g = x; g < x + 256; g += 4 * s) {
      q_setptr(0, g); q_setptr(1, g); q_setptr(2, tw);
      ASM(BODY "hwloop %[n], 1f\n"
        "lpwr %[a], 0, %[f]\n lpwr %[b], 0, %[f]\n lpwr %[c], 0, %[f]\n lpwr %[d], 0, %[k]\n"
        "paddh %[t0], %[a], %[c]\n psubh %[t1], %[a], %[c]\n paddh %[t2], %[b], %[d]\n psubh %[t3], %[b], %[d]\n"
        "paddh %[a], %[t0], %[t2]\n psubh %[b], %[t0], %[t2]\n psubjh %[c], %[t1], %[t3]\n paddjh %[d], %[t1], %[t3]\n"
        "lpw %[t1], 2, 4\n lpw %[t2], 2, 4\n cmulq15 %[c], %[c], %[t1]\n lpw %[t3], 2, 4\n"
        "cmulq15 %[b], %[b], %[t2]\n cmulq15 %[d], %[d], %[t3]\n"
        "spwr %[a], 1, %[f]\n spwr %[b], 1, %[f]\n spwr %[c], 1, %[f]\n 1: spwr %[d], 1, %[k]\n" END
        : [a]"=&r"(a), [b]"=&r"(b), [c]"=&r"(c), [d]"=&r"(d), [t0]"=&r"(t0), [t1]"=&r"(t1), [t2]"=&r"(t2), [t3]"=&r"(t3)
        : [n]"r"(n), [f]"r"(fw), [k]"r"(bk) : "memory");
    }
    tw += 3 * s;
  }
  int32_t n = 64, q;
  q_setptr(0, x); q_setptr(1, fft_rev);
  ASM(BODY "hwloop %[n], 1f\n"
    "lpw %[a], 0, 4\n lpw %[b], 0, 4\n lpw %[c], 0, 4\n lpw %[d], 0, 4\n lph %[q], 1, 2\n"
    "paddh %[t0], %[a], %[c]\n psubh %[t1], %[a], %[c]\n paddh %[t2], %[b], %[d]\n psubh %[t3], %[b], %[d]\n add %[q], %[q], %[o]\n"
    "paddh %[a], %[t0], %[t2]\n psubh %[b], %[t0], %[t2]\n psubjh %[c], %[t1], %[t3]\n paddjh %[d], %[t1], %[t3]\n"
    "sw %[a], 0(%[q])\n sw %[b], 512(%[q])\n sw %[c], 256(%[q])\n 1: sw %[d], 768(%[q])\n" END
    : [a]"=&r"(a), [b]"=&r"(b), [c]"=&r"(c), [d]"=&r"(d), [t0]"=&r"(t0), [t1]"=&r"(t1), [t2]"=&r"(t2), [t3]"=&r"(t3), [q]"=&r"(q)
    : [n]"r"(n), [o]"r"(out) : "memory");
}
int64_t dot_q(const q15 *restrict a, const q15 *restrict b, int n) {
  int32_t p, q, c = n >> 1;
  q_setptr(0, a); q_setptr(1, b); p = q_lpw(0, 4); q = q_lpw(1, 4); qa_mac(QD_MACD, 0, 1, 0, 0);
  ASM(BODY "hwloop %[c], 1f\n maclp " MACD ", 0, %[p], %[p], %[q], 0\n 1: lpw %[q], 1, 4\n" END : [p]"+r"(p), [q]"+r"(q) : [c]"r"(c) : "memory");
  return (int64_t)((uint64_t)(uint32_t)q_rdstate(3) << 32 | (uint32_t)q_rdstate(2));
}
/* two columns at once */
void matmul_q(const q15 *restrict a, const q15 *restrict bt, q15 *restrict c, int n) {
  int32_t k = n >> 1; q_setptr(3, c);
  for (int i = 0; i < n; i++, a += n) { const q15 *b = bt;
    for (int j = 0; j < n; j += 2, b += 2 * n) { int32_t r, u, v;
      q_setptr(0, a); q_setptr(1, b); q_setptr(2, b + n); r = q_lpw(0, 4); u = q_lpw(1, 4); v = q_lpw(2, 4); qa_mac(QD_CMAC, 0, 1, 0, 0);
      ASM(BODY "hwloop %[k], 1f\n maclp " MACD ", 0, %[u], %[r], %[u], 1\n maclp " MACD ", 1, %[v], %[r], %[v], 2\n 1: lpw %[r], 0, 4\n" END
        : [r]"+r"(r), [u]"+r"(u), [v]"+r"(v) : [k]"r"(k) : "memory");
      u = qa_read(0, 15, QD_S16 | QD_RND); v = qa_read(1, 15, QD_S16 | QD_RND); r = q_packll(u, v); q_spw(3, r, 4); } }
}
void corr_q(const c15 *restrict x, const c15 *restrict ref, int len, c15 *restrict y, int lags) {
  q_setptr(2, y);
  for (int l = 0; l < lags; l++, x++) { int32_t a, b;
    q_setptr(0, x); q_setptr(1, ref); a = q_lpw(0, 4); b = q_lpw(1, 4); qa_mac(QD_CMAC, 0, 1, 0, 0);
    ASM(BODY "hwloop %[n], 1f\n maclp " CMACC ", 0, %[a], %[a], %[b], 0\n 1: lpw %[b], 1, 4\n" END : [a]"+r"(a), [b]"+r"(b) : [n]"r"(len) : "memory");
    a = qa_read(0, 15, QD_S16 | QD_RND); b = qa_read(1, 15, QD_S16 | QD_RND); a = q_packll(a, b); q_spw(2, a, 4); }
}
void limiter_q(const q15 *restrict x, q15 gain, q15 limit, q15 *restrict y, int n, q15 *peak) {
  int32_t g = q_packll(gain, gain), hi = q_packll(limit, limit), lo = q_packll(-limit, -limit), v, w, pk = 0, c = n >> 1;
  q_setptr(0, x); q_setptr(1, y); v = q_lpw(0, 4);
  ASM(BODY "hwloop %[c], 1f\n pmulq15 %[w], %[v], %[g]\n lpw %[v], 0, 4\n pmin16 %[w], %[w], %[hi]\n pmax16 %[w], %[w], %[lo]\n pmax16 %[pk], %[pk], %[w]\n 1: spw %[w], 1, 4\n" END
    : [v]"+r"(v), [w]"=&r"(w), [pk]"+r"(pk) : [c]"r"(c), [g]"r"(g), [hi]"r"(hi), [lo]"r"(lo) : "memory");
  *peak = q_max(pk << 16 >> 16, pk >> 16);
}
/* branch metrics as pairs {14 - c, c}; every butterfly uses one of the four */
#define BM uint32_t a = soft[2*t], b = soft[2*t+1], m0, m1, m2, m3; \
  m0 = a + b; m1 = a + 7 - b; m2 = 14 - m1; m3 = 14 - m0; uint32_t w0 = m3 << 16 | m0, w1 = m2 << 16 | m1, w2 = m1 << 16 | m2, w3 = m0 << 16 | m3;
void vit_q(const uint8_t *restrict soft, uint32_t *restrict dec, int steps) {
  static uint32_t m[2][32]; uint32_t *o = m[0], *nw = m[1];
  for (int i = 0; i < 32; i++) o[i] = i ? 4000u << 16 | 4000 : 4000u << 16;
  q_setptr(3, dec);
  for (int t = 0; t < steps; t++) {
    BM
    q_setptr(0, o); q_setptr(1, nw); q_setptr(2, nw + 16);
#define PAIR(x, y) { int32_t p = q_lpw(0, 4), q = q_lpw(0, 4), u = q_acs2(p, w##x), v = q_acs2(q, w##y), l = q_packll(u, v), h = q_packhh(u, v); q_spw(1, l, 4); q_spw(2, h, 4); }
    VIT_PAIRS(PAIR)
    int32_t d0 = q_rdstate(6), d1 = q_rdstate(7); uint32_t *z = o; o = nw; nw = z; q_spw(3, d0, 4); q_spw(3, d1, 4);
  }
}
/* only ACS: two of them for each butterfly, decisions collected by shifts */
void vit_a(const uint8_t *restrict soft, uint32_t *restrict dec, int steps) {
  static uint32_t m[2][32]; uint32_t *o = m[0], *nw = m[1];
  for (int i = 0; i < 32; i++) o[i] = i ? 4000u << 16 | 4000 : 4000u << 16;
  for (int t = 0; t < steps; t++) {
    BM
    const uint32_t *p = o; uint16_t *n0 = (uint16_t *)nw, *n1 = n0 + 32; uint32_t d0 = 0, d1 = 0;
#define FLY(c, e) { uint32_t s = *p++, u = q_acs(s, w##c), v = q_acs(s, w##e); *n0++ = u; *n1++ = v; d0 = d0 >> 1 | (u >> 16) << 31; d1 = d1 >> 1 | (v >> 16) << 31; }
#define ONE(c) ONE_##c
#define ONE_0 FLY(0, 3)
#define ONE_1 FLY(1, 2)
#define ONE_2 FLY(2, 1)
#define ONE_3 FLY(3, 0)
#define TWO(x, y) ONE(x) ONE(y)
    VIT_PAIRS(TWO)
    dec[2*t] = d0; dec[2*t+1] = d1; uint32_t *z = o; o = nw; nw = z;
  }
}
