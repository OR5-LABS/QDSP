/* All DSP kernels, plain C and DSP instructions, on the same data: cycles and checksums.
   Every kernel runs three times; the last run is reported (branch predictor trained). */
#define DATA_HERE
#include "kernels.h"
int dhr_printf(const char *f, ...); uint32_t read_mtime(void);
static int bad, tests;
static uint32_t buf[600], buf2[300] __attribute__((aligned(4)));
static uint32_t sum(const void *p, int words) { const uint32_t *w = p; uint32_t h = 0x811C9DC5u; while (words--) { h = (h ^ *w++) * 0x01000193u; h ^= h >> 15; } return h; }
static void copy(void *d, const void *s, int words) { uint32_t *a = d; const uint32_t *b = s; while (words--) *a++ = *b++; }
static void line(const char *name, uint32_t tc, uint32_t tq, uint32_t hc, uint32_t hq, uint32_t want) {
  int ok = hc == want && hq == want; tests++; bad += !ok; uint32_t g = (tc * 100 + tq / 2) / tq;
  dhr_printf("%s %d %d  %d.%d%d  %s\n", name, (int)tc, (int)tq, (int)(g / 100), (int)(g / 10 % 10), (int)(g % 10), ok ? "ok" : "WRONG");
}
#define TIME(t, prep, call) for (int r = 0; r < 3; r++) { prep; __asm__ volatile("" ::: "memory"); uint32_t s_ = read_mtime(); call; __asm__ volatile("" ::: "memory"); t = read_mtime() - s_; }
#define RUN(name, res, words, cc, cq, want) { uint32_t t0, t1, h0, h1; TIME(t0, , cc) h0 = sum(res, words); for (int i = 0; i < words; i++) buf[i] = 0; TIME(t1, , cq) h1 = sum(res, words); line(name, t0, t1, h0, h1, want); }
int main(void) {
  uint32_t t0, t1, t2, h0, h1; q15 *y = (q15 *)buf; c15 *z = (c15 *)buf;
  dhr_printf("QDSP kernels: cycles in plain C, with DSP instructions, gain, results against the reference\n");
  RUN("FIR 32 taps, 256 samples, Q15 :", buf, 128, fir_c(sig, h32, 32, y, 256), fir_q(sig, h32, 32, y, 256), EXP_FIR32)
  RUN("FIR 64 taps, 256 samples, Q15 :", buf, 128, fir_c(sig, h64, 64, y, 256), fir_q(sig, h64, 64, y, 256), EXP_FIR64)
  RUN("2 biquads, 256 samples, Q15   :", buf, 128, biquad_c(sig, bq, 2, y, 256), biquad_q(sig, bq, 2, y, 256), EXP_BIQUAD)
  RUN("1 biquad, 256 samples, Q31    :", buf, 256, biquad31_c(sig31, bq31, GAIN31, (q31 *)buf, 256), biquad31_q(sig31, bq31, GAIN31, (q31 *)buf, 256), EXP_BIQUAD31)
  TIME(t0, copy(buf2, cplx, 256), fft256_c((c15 *)buf2, z)) h0 = sum(buf, 256);
  for (int i = 0; i < 256; i++) buf[i] = 0;
  TIME(t1, copy(buf2, cplx, 256), fft256_q((c15 *)buf2, z)) h1 = sum(buf, 256);
  line("FFT 256 points, complex Q15   :", t0, t1, h0, h1, EXP_FFT);
  RUN("dot product, 256 elements, Q15:", buf, 2, *(int64_t *)buf = dot_c(sig, vecb, 256), *(int64_t *)buf = dot_q(sig, vecb, 256), EXP_DOT)
  RUN("matrix product 16 x 16, Q15   :", buf, 128, matmul_c(mata, matbt, y, 16), matmul_q(mata, matbt, y, 16), EXP_MATMUL)
  RUN("correlation 64 x 32, complex  :", buf, 32, corr_c((c15 *)rxsig, (c15 *)preamble, 64, z, 32), corr_q((c15 *)rxsig, (c15 *)preamble, 64, z, 32), EXP_CORR)
  RUN("gain, limit, peak, 256 samples:", buf, 129, (buf[128] = 0, limiter_c(sig, GAIN15, LIMIT15, y, 256, y + 256)), (buf[128] = 0, limiter_q(sig, GAIN15, LIMIT15, y, 256, y + 256)), EXP_LIMITER)
  /* decoder: decisions of all states, then the decoded bits against the bits sent */
  static uint8_t bits[264]; int e = 0; uint32_t tb, h2;
  TIME(t0, , vit_c(soft, buf, VIT_STEPS)) h0 = sum(buf, 2 * VIT_STEPS); for (int i = 0; i < 2 * VIT_STEPS; i++) buf[i] = 0;
  TIME(t2, , vit_a(soft, buf, VIT_STEPS)) h2 = sum(buf, 2 * VIT_STEPS); for (int i = 0; i < 2 * VIT_STEPS; i++) buf[i] = 0;
  TIME(t1, , vit_q(soft, buf, VIT_STEPS)) h1 = sum(buf, 2 * VIT_STEPS);
  line("Viterbi K=7, 262 steps, ACS   :", t0, t2, h0, h2, EXP_VITDEC);
  line("Viterbi K=7, 262 steps, ACS2  :", t0, t1, h0, h1, EXP_VITDEC);
  TIME(tb, , vit_trace(buf, VIT_STEPS, bits)) for (int i = 0; i < VIT_STEPS; i++) e += bits[i] != sent[i];
  tests++; bad += e != 0; dhr_printf("Viterbi traceback (plain C)   : %d cycles, %d wrong bits\n", (int)tb, e);
  dhr_printf(bad ? "DSP: FAIL (%d of %d)\n" : "DSP: PASS (%d wrong of %d)\n", bad, tests);
  return 0;
}
