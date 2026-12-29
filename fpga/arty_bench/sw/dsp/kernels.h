#ifndef KERNELS_H
#define KERNELS_H
#include <stdint.h>
#include "data.h"
typedef int16_t q15; typedef int32_t q31; typedef struct { q15 re, im; } c15;
/* every kernel twice: _c = plain C, _q = with the DSP instructions */
#define BOTH(ret, name, args) ret name##_c args; ret name##_q args;
BOTH(void, fir, (const q15 *restrict x, const q15 *restrict hr, int taps, q15 *restrict y, int n))   /* n outputs, n even; hr reversed */
BOTH(void, biquad, (const q15 *restrict x, const q15 *restrict coef, int sections, q15 *restrict y, int n))
BOTH(void, biquad31, (const q31 *restrict x, const q31 *restrict coef, q31 gain, q31 *restrict y, int n))
BOTH(void, fft256, (c15 *restrict x, c15 *restrict out))                                              /* x is overwritten */
BOTH(int64_t, dot, (const q15 *restrict a, const q15 *restrict b, int n))
BOTH(void, matmul, (const q15 *restrict a, const q15 *restrict bt, q15 *restrict c, int n))
BOTH(void, corr, (const c15 *restrict x, const c15 *restrict ref, int len, c15 *restrict y, int lags))
BOTH(void, limiter, (const q15 *restrict x, q15 gain, q15 limit, q15 *restrict y, int n, q15 *peak))
void vit_c(const uint8_t *restrict soft, uint32_t *restrict dec, int steps);       /* path metrics and decisions */
void vit_a(const uint8_t *restrict soft, uint32_t *restrict dec, int steps);       /* with ACS, the instruction of the first QDSP */
void vit_q(const uint8_t *restrict soft, uint32_t *restrict dec, int steps);       /* with ACS2 */
void vit_trace(const uint32_t *restrict dec, int steps, uint8_t *restrict bits);
#endif
