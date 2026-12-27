// 汎用の道と AVX2 の道で共有する部品(この C のターゲットの中だけで使う)
#ifndef HAJIME_INFERENCE_KERNELS_INTERNAL_H
#define HAJIME_INFERENCE_KERNELS_INTERNAL_H

#include "include/inference_kernels.h"

#include <math.h>
#include <string.h>

// 単精度の掛け算と足し算を 1 つの FMA にまとめない(まとめると，どの道でも同じ結果になる，が崩れる)
#pragma STDC FP_CONTRACT OFF
#if defined(__clang__)
#pragma clang fp contract(off)
#endif

/// 正の無限大(Windows の INFINITY は大きすぎる定数で書かれていて，clang が警告するので組み込みを使う)
#if defined(__clang__) || defined(__GNUC__)
#define HIK_INFINITY __builtin_inff()
#else
#define HIK_INFINITY INFINITY
#endif

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
#define HIK_X86 1
#else
#define HIK_X86 0
#endif

enum {
    HIK_TYPE_Q4_0 = 2,
    HIK_TYPE_Q5_0 = 6,
    HIK_TYPE_Q5_1 = 7,
    HIK_TYPE_Q8_0 = 8,
    HIK_TYPE_Q4_K = 12,
    HIK_TYPE_Q6_K = 14,
    HIK_TYPE_IQ4_NL = 20,
};

/// 半精度のビットを単精度にする(正確)
static inline float hik_half_to_float(uint16_t half) {
    uint32_t sign = (uint32_t)(half & 0x8000) << 16;
    uint32_t exponent = (half >> 10) & 0x1F;
    uint32_t mantissa = half & 0x3FF;
    uint32_t bits;
    if (exponent == 0) {
        if (mantissa == 0) {
            bits = sign;
        } else {
            // 非正規化数: 仮数 × 2^-24
            float magnitude = (float)mantissa * 5.9604644775390625e-8f;
            memcpy(&bits, &magnitude, 4);
            bits |= sign;
        }
    } else if (exponent == 0x1F) {
        bits = sign | 0x7F800000u | (mantissa << 13);
    } else {
        bits = sign | ((exponent + 112) << 23) | (mantissa << 13);
    }
    float result;
    memcpy(&result, &bits, 4);
    return result;
}

/// 単精度を半精度の精度に丸めた値(最も近い値へ，中間は偶数へ．Swift の HalfPrecision.rounded と同じ)
static inline float hik_round_to_half(float value) {
    uint32_t bits;
    memcpy(&bits, &value, 4);
    uint32_t sign = bits & 0x80000000u;
    bits ^= sign;
    uint32_t half;
    if (bits >= 0x47800000u) {
        half = bits > 0x7F800000u ? 0x7E00 : 0x7C00;
    } else if (bits < 0x38800000u) {
        float magic;
        uint32_t magic_bits = 0x3F000000u;
        memcpy(&magic, &magic_bits, 4);
        float shifted;
        memcpy(&shifted, &bits, 4);
        float sum = shifted + magic;
        uint32_t sum_bits;
        memcpy(&sum_bits, &sum, 4);
        half = sum_bits - magic_bits;
    } else {
        uint32_t odd = (bits >> 13) & 1;
        half = (bits + 0xC8000FFFu + odd) >> 13;
    }
    return hik_half_to_float((uint16_t)(half | (sign >> 16)));
}

static inline uint16_t hik_load_u16(const uint8_t *p) {
    return (uint16_t)(p[0] | (p[1] << 8));
}

/// q4_K の 32 個ごとの尺度と最小値(6 ビットずつ 12 バイトに詰めたもの．ggml の get_scale_min_k4)
static inline void hik_q4_K_scale_min(int index, const uint8_t *bytes, uint8_t *scale, uint8_t *minimum) {
    if (index < 4) {
        *scale = bytes[index] & 63;
        *minimum = bytes[index + 4] & 63;
    } else {
        *scale = (uint8_t)((bytes[index + 4] & 0x0F) | ((bytes[index - 4] >> 6) << 4));
        *minimum = (uint8_t)((bytes[index + 4] >> 4) | ((bytes[index] >> 6) << 4));
    }
}

/// iq4_nl の 16 の値(ggml の kvalues_iq4nl)
extern const int8_t hik_iq4_values[16];

/// 8 つの単精度の和(ggml の hsum_float_8 と同じ順: ((0+4)+(2+6)) + ((1+5)+(3+7)))
static inline float hik_sum8(const float *v) {
    float r0 = v[0] + v[4], r1 = v[1] + v[5], r2 = v[2] + v[6], r3 = v[3] + v[7];
    return (r0 + r2) + (r1 + r3);
}

/// ggml_v_expf の 1 要素(汎用の道．FMA は fmaf)
float hik_exp_generic_one(float x);

#if defined(__aarch64__) || defined(_M_ARM64)
#define HIK_ARM64 1
#else
#define HIK_ARM64 0
#endif

#if HIK_ARM64
int32_t hik_mul_mat_neon(int32_t weight_type, const uint8_t *weights, size_t row_bytes, int32_t rows, int32_t columns,
                         const void *activations, int32_t tokens, float *output, int32_t output_stride, int32_t dotprod);
#endif

#if HIK_X86
int32_t hik_mul_mat_avx2(int32_t weight_type, const uint8_t *weights, size_t row_bytes, int32_t rows, int32_t columns,
                         const void *activations, int32_t tokens, float *output, int32_t output_stride);
void hik_silu_mul_avx2(float *gate, const float *up, int32_t n);
void hik_attend_avx2(const float *query, const uint16_t *keys, const uint16_t *values, int32_t row_stride, int32_t head_count,
                     int32_t key_value_head_count, int32_t head_dim, float scale, int32_t prefix, const int32_t *extra,
                     int32_t extra_count, float *output);
void hik_exp_avx2(const float *x, float *y, int32_t n);
void hik_to_halves_avx2(const float *x, uint16_t *y, int32_t n);
#endif

#endif
