// a64-fp.c – Gleitkomma- und NEON-Test (dynamisch gegen libSystem). Gibt Prüfsummen aus; die Referenz ist derselbe Quelltext nativ auf
// einem arm64-Mac (Unterschiede in NaN-Bits, Rundung, Flags, Sättigung fallen so auf). Danach Zeit je Kern in ms auf stderr.
#include <arm_neon.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/time.h>
static uint64_t h = 1469598103934665603ULL;
static void mix(uint64_t v) { for (int i = 0; i < 8; i++) { h ^= (v >> (8 * i)) & 0xff; h *= 1099511628211ULL; } }
static void md(double d) { union { double d; uint64_t u; } c = {d}; mix(c.u); }
static void mf(float f) { union { float f; uint32_t u; } c = {f}; mix(c.u); }
static double now(void) { struct timeval t; gettimeofday(&t, 0); return t.tv_sec * 1e3 + t.tv_usec / 1e3; }
static void done(const char *n, double t0) { printf("%-10s %016llx\n", n, (unsigned long long)h); fprintf(stderr, "%-10s ms=%.0f\n", n, now() - t0); h = 1469598103934665603ULL; }
#define N 4096
static float a[N], b[N], c[N]; static double da[N], db[N]; static int16_t s16[N]; static uint8_t u8[N];
static volatile double vz = 0.0;
int main(void) {
	for (int i = 0; i < N; i++) { a[i] = (float)(i % 97) * 0.37f - 11.0f; b[i] = (float)(i % 31) * 1.25f + 0.5f; da[i] = i * 0.001 - 1.5; db[i] = 1.0 / (i + 1); s16[i] = (int16_t)(i * 733); u8[i] = (uint8_t)(i * 31 + 7); }
	double t0 = now();
	for (int r = 0; r < 200; r++) { double s = 0, p = 1; for (int i = 0; i < N; i++) { s += da[i] * db[i] + sqrt(fabs(da[i])); p *= 1.0 + db[i] * 1e-3; } md(s); md(p); md(s / (p + r)); }
	done("scalar", t0); t0 = now();
	for (int r = 0; r < 200; r++) { float32x4_t acc = vdupq_n_f32(0); for (int i = 0; i < N; i += 4) { float32x4_t x = vld1q_f32(a + i), y = vld1q_f32(b + i); acc = vfmaq_f32(acc, x, y); vst1q_f32(c + i, vdivq_f32(vsqrtq_f32(vabsq_f32(x)), y)); } mf(vaddvq_f32(acc)); mf(c[r * 7 % N]); mf(vmaxvq_f32(vld1q_f32(c + (r % 1000) * 4))); }
	done("neon-f32", t0); t0 = now();
	for (int r = 0; r < 200; r++) { int32x4_t acc = vdupq_n_s32(0); uint8x16_t m = vdupq_n_u8((uint8_t)r); for (int i = 0; i < N; i += 8) { int16x8_t x = vld1q_s16(s16 + i); int16x8_t q = vqaddq_s16(x, vdupq_n_s16(20000)); acc = vmlal_s16(acc, vget_low_s16(q), vget_high_s16(x)); } for (int i = 0; i < N; i += 16) { uint8x16_t v = veorq_u8(vld1q_u8(u8 + i), m); uint8x16_t tb = vqtbl1q_u8(v, vandq_u8(v, vdupq_n_u8(15))); mix(vaddlvq_u8(vcntq_u8(tb)) + vmaxvq_u8(vqsubq_u8(tb, m))); } mix((uint32_t)vaddvq_s32(acc)); }
	done("neon-int", t0); t0 = now();
	{ double z = vz; double specials[] = {0.0, -0.0, 1.0, -1.0, 2.5, -2.5, 0.5, 1e300, -1e300, 1e-310, INFINITY, -INFINITY, z / z, -(z / z), 9.3e18, -9.3e18, 4294967296.5};
	  int n = sizeof specials / sizeof *specials;
	  for (int i = 0; i < n; i++) for (int j = 0; j < n; j++) { double x = specials[i], y = specials[j];
		md(x + y); md(x - y); md(x * y); md(x / y); md(fmin(x, y)); md(fmax(x, y)); md(sqrt(x)); md(fma(x, y, x)); mix((x < y) | (x == y) << 1 | (x > y) << 2 | (x <= y) << 3 | isunordered(x, y) << 4);
		mf((float)x * (float)y); mf((float)x); md(rint(x)); md(floor(y)); md(ceil(x)); md(trunc(y)); md(round(x)); mix((uint64_t)(int64_t)x); mix((uint64_t)x); mix((uint32_t)(int32_t)y); mix((uint32_t)y); mix((uint64_t)llrint(y));
		float32x2_t p = {(float)x, (float)y}, q = {(float)y, (float)x}; mf(vget_lane_f32(vmin_f32(p, q), 0)); mf(vget_lane_f32(vmaxnm_f32(p, q), 1)); mix(vget_lane_u32(vreinterpret_u32_s32(vcvt_s32_f32(p)), 0)); mf(vget_lane_f32(vrecps_f32(p, q), 0)); mf(vget_lane_f32(vrsqrte_f32(p), 0)); } }
	done("specials", t0); t0 = now();
	for (int r = 0; r < 20; r++) { double s = 0; for (int i = 1; i < 3000; i++) s += sin(i * 0.01 + r) * exp(-i * 0.001) + log((double)i) + pow(1.0001, i) + atan2(i, r + 1); md(s); }
	done("libm", t0); t0 = now();
	return 0;
}
