/* The kernels in plain C for RV32IM. Written as one would for this core: 32-bit sums where the
   data allow it, no aliasing, unrolling left to the compiler (same flags as CoreMark). */
#include "kernels.h"
static inline int32_t sat16(int32_t v) { return v > 32767 ? 32767 : v < -32768 ? -32768 : v; }
static inline int32_t r15(int32_t v) { return sat16((v + 16384) >> 15); }

void fir_c(const q15 *restrict x, const q15 *restrict hr, int taps, q15 *restrict y, int n) {
  for (int i = 0; i < n; i++) { int32_t s = 0; const q15 *p = x + i; for (int k = 0; k < taps; k++) s += hr[k] * p[k]; y[i] = r15(s); }
}
/* direct form 1; coefficients b0 b1 b2 a1 a2 (a with the sign for adding), Q14 */
void biquad_c(const q15 *restrict x, const q15 *restrict coef, int sections, q15 *restrict y, int n) {
  for (int s = 0; s < sections; s++, coef += 6) {
    int32_t b0 = coef[0], b1 = coef[1], b2 = coef[2], a1 = coef[3], a2 = coef[5], x1 = 0, x2 = 0, y1 = 0, y2 = 0; const q15 *in = s ? y : x;
    for (int i = 0; i < n; i++) { int32_t v = in[i], r = sat16((b0*v + b1*x1 + b2*x2 + a1*y1 + a2*y2 + 8192) >> 14); x2 = x1; x1 = v; y2 = y1; y1 = r; y[i] = r; }
  }
}
/* 32-bit data and coefficients (Q30), 64-bit sum, output gain in Q31 */
void biquad31_c(const q31 *restrict x, const q31 *restrict c, q31 gain, q31 *restrict y, int n) {
  int32_t x1 = 0, x2 = 0, y1 = 0, y2 = 0;
  for (int i = 0; i < n; i++) { int32_t v = x[i];
    int64_t s = (int64_t)c[0]*v + (int64_t)c[1]*x1 + (int64_t)c[2]*x2 + (int64_t)c[3]*y1 + (int64_t)c[4]*y2 + (1 << 29); s >>= 30;
    int32_t r = s > INT32_MAX ? INT32_MAX : s < INT32_MIN ? INT32_MIN : (int32_t)s; x2 = x1; x1 = v; y2 = y1; y1 = r;
    y[i] = (int32_t)(((int64_t)r * gain + (1 << 30)) >> 31); }                       /* gain is not -1 */
}
static inline c15 cmul(int32_t re, int32_t im, c15 w) { return (c15){ r15(re*w.re - im*w.im), r15(re*w.im + im*w.re) }; }
/* radix 4, decimation in frequency; every addition halves, so the result is the transform / 256 */
void fft256_c(c15 *restrict x, c15 *restrict out) {
  const c15 *tw = (const c15 *)fft_tw;
  for (int s = 64; s > 1; s >>= 2) {
    for (int g = 0; g < 256; g += 4 * s) for (int j = 0; j < s; j++) {
      c15 *p = x + g + j; const c15 *w = tw + 3 * j;
      int32_t ar = p[0].re, ai = p[0].im, br = p[s].re, bi = p[s].im, cr = p[2*s].re, ci = p[2*s].im, dr = p[3*s].re, di = p[3*s].im;
      int32_t t0r = (ar+cr)>>1, t0i = (ai+ci)>>1, t1r = (ar-cr)>>1, t1i = (ai-ci)>>1, t2r = (br+dr)>>1, t2i = (bi+di)>>1, t3r = (br-dr)>>1, t3i = (bi-di)>>1;
      p[0] = (c15){ (t0r+t2r)>>1, (t0i+t2i)>>1 };
      p[s]   = cmul((t0r-t2r)>>1, (t0i-t2i)>>1, w[1]);
      p[2*s] = cmul((t1r+t3i)>>1, (t1i-t3r)>>1, w[0]);
      p[3*s] = cmul((t1r-t3i)>>1, (t1i+t3r)>>1, w[2]);
    }
    tw += 3 * s;
  }
  for (int g = 0; g < 64; g++) {
    c15 *p = x + 4*g, *q = (c15 *)((char *)out + fft_rev[g]);
    int32_t ar = p[0].re, ai = p[0].im, br = p[1].re, bi = p[1].im, cr = p[2].re, ci = p[2].im, dr = p[3].re, di = p[3].im;
    int32_t t0r = (ar+cr)>>1, t0i = (ai+ci)>>1, t1r = (ar-cr)>>1, t1i = (ai-ci)>>1, t2r = (br+dr)>>1, t2i = (bi+di)>>1, t3r = (br-dr)>>1, t3i = (bi-di)>>1;
    q[0]   = (c15){ (t0r+t2r)>>1, (t0i+t2i)>>1 }; q[128] = (c15){ (t0r-t2r)>>1, (t0i-t2i)>>1 };
    q[64]  = (c15){ (t1r+t3i)>>1, (t1i-t3r)>>1 }; q[192] = (c15){ (t1r-t3i)>>1, (t1i+t3r)>>1 };
  }
}
int64_t dot_c(const q15 *restrict a, const q15 *restrict b, int n) { int64_t s = 0; for (int i = 0; i < n; i++) s += a[i] * b[i]; return s; }
void matmul_c(const q15 *restrict a, const q15 *restrict bt, q15 *restrict c, int n) {
  for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) { int32_t s = 0; for (int k = 0; k < n; k++) s += a[i*n+k] * bt[j*n+k]; c[i*n+j] = r15(s); }
}
/* y[l] = sum x[l+k] * conj(ref[k]) */
void corr_c(const c15 *restrict x, const c15 *restrict ref, int len, c15 *restrict y, int lags) {
  for (int l = 0; l < lags; l++) { int32_t re = 0, im = 0; const c15 *p = x + l;
    for (int k = 0; k < len; k++) { int32_t a = p[k].re, b = p[k].im, c = ref[k].re, d = ref[k].im; re += a*c + b*d; im += b*c - a*d; }
    y[l] = (c15){ r15(re), r15(im) }; }
}
void limiter_c(const q15 *restrict x, q15 gain, q15 limit, q15 *restrict y, int n, q15 *peak) {
  int32_t g = gain, m = limit, pk = 0;
  for (int i = 0; i < n; i++) { int32_t v = (x[i] * g + 16384) >> 15; if (v > m) v = m; if (v < -m) v = -m; y[i] = v; if (v > pk) pk = v; }
  *peak = pk;
}
/* K = 7, rate 1/2, polynomials 171 133 (octal), soft bits 0..7. State = last six bits, newest on top.
   The predecessors of states s and s + 32 are 2s and 2s + 1. */
void vit_c(const uint8_t *restrict soft, uint32_t *restrict dec, int steps) {
  static uint16_t m[2][64]; uint16_t *o = m[0], *nw = m[1];
  for (int i = 1; i < 64; i++) o[i] = 4000;
  o[0] = 0;
  for (int t = 0; t < steps; t++) {
    uint32_t bm[4], d0 = 0, d1 = 0, a = soft[2*t], b = soft[2*t+1];
    bm[0] = a + b; bm[1] = a + 7 - b; bm[2] = 7 - a + b; bm[3] = 14 - a - b;
    for (int s = 0; s < 32; s++) {
      uint32_t p0 = o[2*s], p1 = o[2*s+1], c = bm[vit_out[s]], e = 14 - c;
      uint32_t u = p0 + c, v = p1 + e; d0 >>= 1; if (v < u) { u = v; d0 |= 0x80000000u; } nw[s] = u;
      u = p0 + e; v = p1 + c; d1 >>= 1; if (v < u) { u = v; d1 |= 0x80000000u; } nw[s+32] = u;
    }
    dec[2*t] = d0; dec[2*t+1] = d1; uint16_t *x = o; o = nw; nw = x;
  }
}
void vit_trace(const uint32_t *restrict dec, int steps, uint8_t *restrict bits) {
  uint32_t s = 0;                                   /* the tail leads to state 0 */
  for (int t = steps - 1; t >= 0; t--) { bits[t] = s >> 5; uint32_t d = dec[2*t + (s >> 5)] >> (s & 31) & 1; s = (s << 1 & 63) | d; }
}
