// 汎用の道(どの CPU でも動く)と，道を選ぶ入り口．計算の決まりはこちらが基準で，AVX2 の道は同じ結果を出す
#include "kernels_internal.h"

#if HIK_X86
#if defined(_WIN32)
// Windows(MSVC と，Swift の clang の Windows の向け先)は intrin.h の __cpuidex と _xgetbv を使う
#include <intrin.h>
#else
#include <cpuid.h>
#endif
#endif

#if HIK_ARM64
#if defined(__APPLE__)
#include <sys/sysctl.h>
#elif defined(_WIN32)
#include <windows.h>
#elif defined(__linux__)
#include <sys/auxv.h>
#endif
#endif

const int8_t hik_iq4_values[16] = {-127, -104, -83, -65, -49, -35, -22, -10, 1, 13, 25, 38, 53, 69, 89, 113};

// MARK: - CPU の機能

#if HIK_X86
static void hik_cpuid(uint32_t leaf, uint32_t subleaf, uint32_t *registers) {
#if defined(_WIN32)
    int values[4];
    __cpuidex(values, (int)leaf, (int)subleaf);
    for (int i = 0; i < 4; i++) registers[i] = (uint32_t)values[i];
#else
    __cpuid_count(leaf, subleaf, registers[0], registers[1], registers[2], registers[3]);
#endif
}

/// XCR0(OS が保存するレジスタの印)．cpuid で OSXSAVE を確かめてから呼ぶ
#if defined(_WIN32) && defined(__clang__)
// clang の _xgetbv は xsave の命令を使う関数の中でだけ呼べる
__attribute__((target("xsave")))
#endif
static uint64_t hik_xgetbv(void) {
#if defined(_WIN32)
    return _xgetbv(0);
#else
    uint32_t low, high;
    __asm__ volatile("xgetbv" : "=a"(low), "=d"(high) : "c"(0));
    return ((uint64_t)high << 32) | low;
#endif
}
#endif

int32_t hik_has_avx2(void) {
#if HIK_X86
    uint32_t r[4];
    hik_cpuid(0, 0, r);
    if (r[0] < 7) return 0;
    hik_cpuid(1, 0, r);
    const uint32_t ecx = r[2];
    const int fma = (ecx >> 12) & 1, osxsave = (ecx >> 27) & 1, avx = (ecx >> 28) & 1, f16c = (ecx >> 29) & 1;
    if (!(fma && osxsave && avx && f16c)) return 0;
    // OS が XMM と YMM のレジスタを保存すること
    if ((hik_xgetbv() & 6) != 6) return 0;
    hik_cpuid(7, 0, r);
    return (r[1] >> 5) & 1;
#else
    return 0;
#endif
}

int32_t hik_has_dotprod(void) {
#if HIK_ARM64
#if defined(__APPLE__)
    int value = 0;
    size_t size = sizeof(value);
    if (sysctlbyname("hw.optional.arm.FEAT_DotProd", &value, &size, NULL, 0) != 0) return 0;
    return value != 0;
#elif defined(_WIN32)
    // PF_ARM_V82_DP_INSTRUCTIONS_AVAILABLE
    return IsProcessorFeaturePresent(43) != 0;
#elif defined(__linux__)
    // HWCAP_ASIMDDP
    return (getauxval(AT_HWCAP) & (1UL << 20)) != 0;
#else
    return 0;
#endif
#else
    return 0;
#endif
}

// MARK: - 活性の量子化

/// ggml の nearest_int(大きな数を足して丸める．中間は偶数へ)
static inline int32_t hik_nearest_int(float value) {
    float biased = value + 12582912.0f;
    int32_t bits;
    memcpy(&bits, &biased, 4);
    return (bits & 0x007FFFFF) - 0x00400000;
}

static inline uint32_t hik_magnitude_bits(float value) {
    uint32_t bits;
    memcpy(&bits, &value, 4);
    return bits & 0x7FFFFFFFu;
}

static void hik_quantize_q8_0(const float *x, hik_block_q8_0 *y, int32_t k, int with_offsets) {
    for (int32_t block = 0; block < k / 32; block++) {
        const float *v = x + block * 32;
        uint32_t largest = 0;
        for (int i = 0; i < 32; i++) {
            uint32_t m = hik_magnitude_bits(v[i]);
            if (m > largest) largest = m;
        }
        float maximum;
        memcpy(&maximum, &largest, 4);
        const float scale = maximum / 127.0f;
        const float inverse = maximum != 0.0f ? 127.0f / maximum : 0.0f;
        int32_t total = 0;
        for (int i = 0; i < 32; i++) {
            // x × (127 / 最大) を偶数への丸めで整数にする(絶対値は 127 以下)
            int32_t q = hik_nearest_int(v[i] * inverse);
            y[block].qs[i] = (int8_t)q;
            total += q;
        }
        y[block].d = hik_round_to_half(scale);
        y[block].s = with_offsets ? hik_round_to_half(scale * (float)total) : 0.0f;
    }
}

static void hik_quantize_q8_K(const float *x, hik_block_q8_K *y, int32_t k) {
    for (int32_t block = 0; block < k / 256; block++) {
        const float *v = x + block * 256;
        uint32_t largest = 0;
        for (int i = 0; i < 256; i++) {
            uint32_t m = hik_magnitude_bits(v[i]);
            if (m > largest) largest = m;
        }
        hik_block_q8_K *out = y + block;
        if (largest == 0) {
            memset(out, 0, sizeof(*out));
            continue;
        }
        // 絶対値の最も大きい値のうち最初のもの(ggml の quantize_row_q8_K_ref と同じ．符号を持つ)
        int first = 0;
        while (hik_magnitude_bits(v[first]) != largest) first++;
        const float inverse = -127.0f / v[first];
        for (int sub = 0; sub < 8; sub++) {
            int32_t halves[2] = {0, 0};
            for (int i = 0; i < 32; i++) {
                int32_t q = hik_nearest_int(inverse * v[sub * 32 + i]);
                if (q > 127) q = 127;
                out->qs[sub * 32 + i] = (int8_t)q;
                halves[i / 16] += q;
            }
            out->sums[sub] = halves[0] + halves[1];
            out->sums16[sub * 2] = (int16_t)halves[0];
            out->sums16[sub * 2 + 1] = (int16_t)halves[1];
        }
        out->d = 1.0f / inverse;
    }
}

void hik_quantize(int32_t activation_type, const float *x, void *y, int32_t k) {
    switch (activation_type) {
    case HIK_ACTIVATION_Q8_0: hik_quantize_q8_0(x, (hik_block_q8_0 *)y, k, 0); break;
    case HIK_ACTIVATION_Q8_1: hik_quantize_q8_0(x, (hik_block_q8_0 *)y, k, 1); break;
    case HIK_ACTIVATION_Q8_K: hik_quantize_q8_K(x, (hik_block_q8_K *)y, k); break;
    default: break;
    }
}

// MARK: - 行列とベクトルの積(汎用の道)

/// 32 個のブロックの重みを整数にする(要素の番号の順)．d は尺度，m は q5_1 の最小値
static void hik_unpack_block32(int32_t type, const uint8_t *p, int8_t *w, float *d, float *m) {
    *d = hik_half_to_float(hik_load_u16(p));
    *m = 0.0f;
    switch (type) {
    case HIK_TYPE_Q8_0:
        memcpy(w, p + 2, 32);
        break;
    case HIK_TYPE_Q4_0:
        for (int i = 0; i < 16; i++) {
            w[i] = (int8_t)((p[2 + i] & 0x0F) - 8);
            w[i + 16] = (int8_t)((p[2 + i] >> 4) - 8);
        }
        break;
    case HIK_TYPE_IQ4_NL:
        for (int i = 0; i < 16; i++) {
            w[i] = hik_iq4_values[p[2 + i] & 0x0F];
            w[i + 16] = hik_iq4_values[p[2 + i] >> 4];
        }
        break;
    case HIK_TYPE_Q5_0:
    case HIK_TYPE_Q5_1: {
        const int header = type == HIK_TYPE_Q5_1 ? 4 : 2;
        if (type == HIK_TYPE_Q5_1) *m = hik_half_to_float(hik_load_u16(p + 2));
        uint32_t high;
        memcpy(&high, p + header, 4);
        const uint8_t *q = p + header + 4;
        const int bias = type == HIK_TYPE_Q5_1 ? 0 : 16;
        for (int i = 0; i < 16; i++) {
            w[i] = (int8_t)(((q[i] & 0x0F) | (((high >> i) & 1) << 4)) - bias);
            w[i + 16] = (int8_t)(((q[i] >> 4) | (((high >> (i + 16)) & 1) << 4)) - bias);
        }
        break;
    }
    default:
        break;
    }
}

static int32_t hik_block32_bytes(int32_t type) {
    switch (type) {
    case HIK_TYPE_Q8_0: return 34;
    case HIK_TYPE_Q4_0: case HIK_TYPE_IQ4_NL: return 18;
    case HIK_TYPE_Q5_0: return 22;
    case HIK_TYPE_Q5_1: return 24;
    default: return 0;
    }
}

/// 32 個のブロックの型: ブロックごとに，要素 4l...4l+3 の整数の和(レーン l)に尺度を FMA で掛けてレーンごとに足し，最後に 8 つを足す
static float hik_dot_block32_generic(int32_t type, const uint8_t *row, const hik_block_q8_0 *a, int32_t blocks) {
    const int32_t bytes = hik_block32_bytes(type);
    float acc[8] = {0, 0, 0, 0, 0, 0, 0, 0};
    for (int32_t b = 0; b < blocks; b++) {
        int8_t w[32];
        float d, m;
        hik_unpack_block32(type, row + b * bytes, w, &d, &m);
        const float scale = d * a[b].d;
        for (int lane = 0; lane < 8; lane++) {
            int32_t s = 0;
            for (int j = 0; j < 4; j++) s += (int32_t)w[lane * 4 + j] * (int32_t)a[b].qs[lane * 4 + j];
            acc[lane] = fmaf((float)s, scale, acc[lane]);
        }
    }
    float result = hik_sum8(acc);
    if (type == HIK_TYPE_Q5_1) {
        for (int32_t b = 0; b < blocks; b++) {
            const float m = hik_half_to_float(hik_load_u16(row + b * bytes + 2));
            result = result + m * a[b].s;
        }
    }
    return result;
}

/// K の型: 256 個の和を整数で正確に求めて単精度にし，尺度 × 活性の尺度を FMA で足す．q4_K の最小値の項も別に足して最後に引く
static float hik_dot_k_generic(int32_t type, const uint8_t *row, const hik_block_q8_K *a, int32_t blocks) {
    float sum = 0.0f, minimum = 0.0f;
    for (int32_t b = 0; b < blocks; b++) {
        int32_t isum = 0;
        if (type == HIK_TYPE_Q4_K) {
            const uint8_t *p = row + b * 144;
            const float d = hik_half_to_float(hik_load_u16(p));
            const float dmin = hik_half_to_float(hik_load_u16(p + 2));
            const uint8_t *packed = p + 4;
            const uint8_t *q = p + 16;
            int32_t imin = 0;
            for (int chunk = 0; chunk < 4; chunk++) {
                uint8_t sl, ml, sh, mh;
                hik_q4_K_scale_min(chunk * 2, packed, &sl, &ml);
                hik_q4_K_scale_min(chunk * 2 + 1, packed, &sh, &mh);
                int32_t low = 0, high = 0;
                for (int i = 0; i < 32; i++) {
                    low += (int32_t)(q[chunk * 32 + i] & 0x0F) * a[b].qs[chunk * 64 + i];
                    high += (int32_t)(q[chunk * 32 + i] >> 4) * a[b].qs[chunk * 64 + 32 + i];
                }
                isum += low * sl + high * sh;
                imin += (int32_t)ml * a[b].sums[chunk * 2] + (int32_t)mh * a[b].sums[chunk * 2 + 1];
            }
            sum = fmaf((float)isum, d * a[b].d, sum);
            minimum = fmaf((float)imin, dmin * a[b].d, minimum);
        } else {
            const uint8_t *p = row + b * 210;
            const float d = hik_half_to_float(hik_load_u16(p + 208));
            for (int half = 0; half < 2; half++) {
                const uint8_t *ql = p + half * 64;
                const uint8_t *qh = p + 128 + half * 32;
                const int8_t *scales = (const int8_t *)(p + 192 + half * 8);
                const int8_t *act = a[b].qs + half * 128;
                for (int part = 0; part < 4; part++) {
                    int32_t first = 0, second = 0;
                    for (int i = 0; i < 32; i++) {
                        const uint8_t source = part % 2 == 0 ? ql[i] : ql[i + 32];
                        const int low = part < 2 ? (source & 0x0F) : (source >> 4);
                        const int value = (low | (((qh[i] >> (part * 2)) & 3) << 4)) - 32;
                        if (i < 16) first += value * act[part * 32 + i];
                        else second += value * act[part * 32 + i];
                    }
                    isum += first * scales[part * 2] + second * scales[part * 2 + 1];
                }
            }
            sum = fmaf((float)isum, d * a[b].d, sum);
        }
    }
    return sum - minimum;
}

static int32_t hik_mul_mat_generic(int32_t type, const uint8_t *weights, size_t row_bytes, int32_t rows, int32_t columns,
                                   const void *activations, int32_t tokens, float *output, int32_t output_stride) {
    const int is_k = type == HIK_TYPE_Q4_K || type == HIK_TYPE_Q6_K;
    if (!is_k && hik_block32_bytes(type) == 0) return -1;
    const int32_t blocks = columns / (is_k ? 256 : 32);
    for (int32_t t = 0; t < tokens; t++) {
        for (int32_t r = 0; r < rows; r++) {
            const uint8_t *row = weights + (size_t)r * row_bytes;
            output[(size_t)t * output_stride + r] = is_k
                ? hik_dot_k_generic(type, row, (const hik_block_q8_K *)activations + (size_t)t * blocks, blocks)
                : hik_dot_block32_generic(type, row, (const hik_block_q8_0 *)activations + (size_t)t * blocks, blocks);
        }
    }
    return 0;
}

int32_t hik_mul_mat(int32_t weight_type, const uint8_t *weights, size_t row_bytes, int32_t rows, int32_t columns,
                    const void *activations, int32_t tokens, float *output, int32_t output_stride, int32_t path) {
#if HIK_X86
    if (path == HIK_PATH_AVX2) return hik_mul_mat_avx2(weight_type, weights, row_bytes, rows, columns, activations, tokens, output, output_stride);
#endif
#if HIK_ARM64
    if (path == HIK_PATH_NEON || path == HIK_PATH_NEON_DOTPROD) {
        return hik_mul_mat_neon(weight_type, weights, row_bytes, rows, columns, activations, tokens, output, output_stride,
                                path == HIK_PATH_NEON_DOTPROD);
    }
#endif
    return hik_mul_mat_generic(weight_type, weights, row_bytes, rows, columns, activations, tokens, output, output_stride);
}

// MARK: - 注意(64 個より少ないトークンの道)

static inline float hik_from_bits_attention(uint32_t bits) {
    float value;
    memcpy(&value, &bits, 4);
    return value;
}

static inline uint32_t hik_bits_attention(float value) {
    uint32_t bits;
    memcpy(&bits, &value, 4);
    return bits;
}

/// 半精度のビットを単精度にする(Swift の HalfLanes.floats と同じ式: 絶対値のビットをずらして 2^112 を掛け，符号を付ける)
static inline float hik_lanes_half_to_float(uint32_t half) {
    const float magnitude = hik_from_bits_attention((half & 0x7FFF) << 13) * 0x1p112f;
    return hik_from_bits_attention(hik_bits_attention(magnitude) | ((half & 0x8000) << 16));
}

/// 単精度を半精度の精度に丸める(Swift の HalfLanes.rounded と同じ式)
static inline float hik_lanes_round(float value) {
    const uint32_t bits = hik_bits_attention(value);
    const uint32_t sign = bits & 0x80000000u;
    const uint32_t magnitude = bits & 0x7FFFFFFFu;
    uint32_t chosen;
    if (magnitude < 0x38800000u) {
        const float small = (hik_from_bits_attention(magnitude) + 0.5f) - 0.5f;
        chosen = hik_bits_attention(small);
    } else {
        chosen = (magnitude + 0x0FFF + ((magnitude >> 13) & 1)) & 0xFFFFE000u;
    }
    return hik_from_bits_attention(chosen | sign);
}

/// 汎用の道．16 個ずつの組を偶数番 8 個・奇数番 8 個に分けて，Swift の SIMD8 のレーンと同じ順で計算する
static void hik_attend_generic(const float *query, const uint16_t *keys, const uint16_t *values, int32_t row_stride, int32_t head_count,
                               int32_t key_value_head_count, int32_t head_dim, float scale, int32_t prefix, const int32_t *extra,
                               int32_t extra_count, float *output) {
    const int32_t groups = head_dim / 16;
    float qe[16][8], qo[16][8], ae[16][8], ao[16][8];
    for (int32_t head = 0; head < head_count; head++) {
        const float *q = query + head * head_dim;
        for (int32_t g = 0; g < groups; g++) {
            for (int i = 0; i < 8; i++) {
                qe[g][i] = hik_round_to_half(q[g * 16 + i * 2]);
                qo[g][i] = hik_round_to_half(q[g * 16 + i * 2 + 1]);
                ae[g][i] = 0;
                ao[g][i] = 0;
            }
        }
        const int32_t offset = head / (head_count / key_value_head_count) * head_dim;
        float maximum = -HIK_INFINITY, sum = 0;
        const int32_t cells = prefix + extra_count;
        for (int32_t order = 0; order < cells; order++) {
            const int32_t cell = order < prefix ? order : extra[order - prefix];
            const uint16_t *k = keys + (size_t)cell * row_stride + offset;
            float products[8] = {0, 0, 0, 0, 0, 0, 0, 0};
            for (int32_t g = 0; g < groups; g++) {
                for (int i = 0; i < 8; i++) {
                    const float even = hik_lanes_half_to_float(k[g * 16 + i * 2]);
                    const float odd = hik_lanes_half_to_float(k[g * 16 + i * 2 + 1]);
                    products[i] = products[i] + (even * qe[g][i] + odd * qo[g][i]);
                }
            }
            const float score = hik_sum8(products) * scale;
            float shrink = 1, weight = 1;
            if (score > maximum) {
                shrink = expf(maximum - score);
                maximum = score;
                for (int32_t g = 0; g < groups; g++) {
                    for (int i = 0; i < 8; i++) {
                        ae[g][i] = hik_lanes_round(ae[g][i] * shrink);
                        ao[g][i] = hik_lanes_round(ao[g][i] * shrink);
                    }
                }
            } else {
                weight = expf(score - maximum);
            }
            const uint16_t *v = values + (size_t)cell * row_stride + offset;
            for (int32_t g = 0; g < groups; g++) {
                for (int i = 0; i < 8; i++) {
                    ae[g][i] = hik_lanes_round(ae[g][i] + hik_lanes_half_to_float(v[g * 16 + i * 2]) * weight);
                    ao[g][i] = hik_lanes_round(ao[g][i] + hik_lanes_half_to_float(v[g * 16 + i * 2 + 1]) * weight);
                }
            }
            sum = sum * shrink + weight;
        }
        const float inverse = sum == 0 ? 0 : 1 / sum;
        float *target = output + head * head_dim;
        for (int32_t g = 0; g < groups; g++) {
            for (int i = 0; i < 8; i++) {
                target[g * 16 + i * 2] = ae[g][i] * inverse;
                target[g * 16 + i * 2 + 1] = ao[g][i] * inverse;
            }
        }
    }
}

void hik_attend(const float *query, const uint16_t *keys, const uint16_t *values, int32_t row_stride, int32_t head_count,
                int32_t key_value_head_count, int32_t head_dim, float scale, int32_t prefix, const int32_t *extra,
                int32_t extra_count, float *output, int32_t avx2) {
#if HIK_X86
    if (avx2) {
        hik_attend_avx2(query, keys, values, row_stride, head_count, key_value_head_count, head_dim, scale, prefix, extra, extra_count, output);
        return;
    }
#else
    (void)avx2;
#endif
    hik_attend_generic(query, keys, values, row_stride, head_count, key_value_head_count, head_dim, scale, prefix, extra, extra_count, output);
}

// MARK: - SiLU と指数関数(ggml_v_expf の 1 要素の版)

static inline float hik_from_bits(uint32_t bits) {
    float value;
    memcpy(&value, &bits, 4);
    return value;
}

static inline uint32_t hik_bits(float value) {
    uint32_t bits;
    memcpy(&bits, &value, 4);
    return bits;
}

float hik_exp_generic_one(float x) {
    const float r = 12582912.0f; // 0x1.8p23
    const float z = fmaf(x, 0x1.715476p+0f, r);
    const float n = z - r;
    const float b = fmaf(-n, 0x1.7f7d1cp-20f, fmaf(-n, 0x1.62e4p-1f, x));
    const uint32_t e = hik_bits(z) << 23;
    const float k = hik_from_bits(e + hik_bits(1.0f));
    const float absolute = hik_from_bits(hik_bits(n) & 0x7FFFFFFFu);
    const float u = b * b;
    const float j = fmaf(fmaf(fmaf(0x1.0e4020p-7f, b, 0x1.573e2ep-5f), u, fmaf(0x1.555e66p-3f, b, 0x1.fffdb6p-2f)), u,
                         0x1.ffffecp-1f * b);
    if (!(absolute > 126.0f)) return fmaf(j, k, k);
    const uint32_t g = n <= 0.0f ? 0x82000000u : 0u;
    const float s1 = hik_from_bits(g + 0x7F000000u);
    const float s2 = hik_from_bits(e - g);
    if (absolute > 192.0f) return s1 * s1;
    return fmaf(s2, j, s2) * s1;
}

void hik_silu_mul(float *gate, const float *up, int32_t n, int32_t avx2) {
    int32_t i = 0;
#if HIK_X86
    if (avx2) {
        hik_silu_mul_avx2(gate, up, n & ~7);
        i = n & ~7;
    }
#else
    (void)avx2;
#endif
    // 8 個ずつの部分は ggml_v_silu の近似(AVX2 の道と同じ値)
    const int32_t vectorized = n & ~7;
    for (; i < vectorized; i++) {
        const float x = gate[i];
        gate[i] = x / (1.0f + hik_exp_generic_one(0.0f - x)) * up[i];
    }
    // 端は ggml と同じく libm の expf
    for (; i < n; i++) {
        const float x = gate[i];
        gate[i] = x / (1.0f + expf(-x)) * up[i];
    }
}

/// 単精度を半精度のビットにする(Swift の HalfPrecision.half と同じ)
static uint16_t hik_float_to_half(float value) {
    uint32_t bits;
    memcpy(&bits, &value, 4);
    const uint32_t sign = bits & 0x80000000u;
    bits ^= sign;
    uint32_t half;
    if (bits >= 0x47800000u) {
        half = bits > 0x7F800000u ? 0x7E00 : 0x7C00;
    } else if (bits < 0x38800000u) {
        const uint32_t magic_bits = 0x3F000000u;
        float magic, shifted;
        memcpy(&magic, &magic_bits, 4);
        memcpy(&shifted, &bits, 4);
        const float sum = shifted + magic;
        uint32_t sum_bits;
        memcpy(&sum_bits, &sum, 4);
        half = sum_bits - magic_bits;
    } else {
        half = (bits + 0xC8000FFFu + ((bits >> 13) & 1)) >> 13;
    }
    return (uint16_t)(half | (sign >> 16));
}

void hik_to_halves(const float *x, uint16_t *y, int32_t n, int32_t avx2) {
    int32_t i = 0;
#if HIK_X86
    if (avx2) {
        hik_to_halves_avx2(x, y, n & ~7);
        i = n & ~7;
    }
#else
    (void)avx2;
#endif
    for (; i < n; i++) y[i] = hik_float_to_half(x[i]);
}

void hik_exp(const float *x, float *y, int32_t n, int32_t avx2) {
#if HIK_X86
    if (avx2) {
        hik_exp_avx2(x, y, n);
        return;
    }
#else
    (void)avx2;
#endif
    for (int32_t i = 0; i < n; i++) y[i] = hik_exp_generic_one(x[i]);
}
