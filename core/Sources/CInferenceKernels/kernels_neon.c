// arm64 の NEON の道(行列とベクトルの積)．NEON は arm64 で必ず使える．8 ビットの内積の命令 sdot(ARMv8.2 の DotProd)は
// 関数ごとに target 属性で使い，使える CPU でだけ呼ぶ(hik_has_dotprod)．sdot の無い CPU では，8 ビットの積(smull)と
// 隣どうしの足し算で同じ整数の和を求める．
// 結果は汎用の道(kernels.c)とビット単位で同じにする:
// - 32 個のブロックの型: 4 要素ずつの整数の和(sdot のレーンがちょうどそれ)を単精度にし，尺度を FMA で掛けてレーンごとに足す．
//   8 つのレーン(4 レーン × 2)の最後の和は ggml の hsum_float_8 と同じ順
// - K の型: 256 個の整数の和を 1 つにしてから，スカラーの FMA で足す
// 1 行の重みを読んで広げたものを，4 つまでのトークンの活性と掛ける
#include "kernels_internal.h"

#if HIK_ARM64
#include <arm_neon.h>

#define HIK_INLINE static inline __attribute__((always_inline))
#if defined(_MSC_VER) && !defined(__clang__)
#define HIK_DOTPROD
#else
#define HIK_DOTPROD __attribute__((target("dotprod")))
#endif

/// 16 個ずつの 2 組の 8 ビットの積を，4 要素ずつの和にする(sdot を使わない道)
HIK_INLINE int32x4_t hik_dot16(int8x16_t a, int8x16_t b) {
    const int16x8_t low = vmull_s8(vget_low_s8(a), vget_low_s8(b));
    const int16x8_t high = vmull_high_s8(a, b);
    // 積の組の和は 16 ビットに収まる(2 × 128 × 127)
    return vpaddlq_s16(vpaddq_s16(low, high));
}

/// 8 レーン(lo が 0...3，hi が 4...7)の単精度の和(((0+4)+(2+6)) + ((1+5)+(3+7)))
HIK_INLINE float hik_neon_sum8(float32x4_t lo, float32x4_t hi) {
    const float32x4_t s = vaddq_f32(lo, hi);
    return (vgetq_lane_f32(s, 0) + vgetq_lane_f32(s, 2)) + (vgetq_lane_f32(s, 1) + vgetq_lane_f32(s, 3));
}

/// q5_0・q5_1 の 5 ビット目(要素 i のビット i)を，立っていれば 0x10 のバイトにする(前の 16 要素と後ろの 16 要素)
HIK_INLINE void hik_neon_fifth_bits(const uint8_t *p, uint8x16_t *low, uint8x16_t *high) {
    uint32_t bits;
    memcpy(&bits, p, 4);
    static const uint8_t masks[16] = {1, 2, 4, 8, 16, 32, 64, 128, 1, 2, 4, 8, 16, 32, 64, 128};
    const uint8x16_t mask = vld1q_u8(masks);
    const uint8x16_t b01 = vcombine_u8(vdup_n_u8((uint8_t)(bits & 0xFF)), vdup_n_u8((uint8_t)((bits >> 8) & 0xFF)));
    const uint8x16_t b23 = vcombine_u8(vdup_n_u8((uint8_t)((bits >> 16) & 0xFF)), vdup_n_u8((uint8_t)(bits >> 24)));
    *low = vandq_u8(vtstq_u8(b01, mask), vdupq_n_u8(0x10));
    *high = vandq_u8(vtstq_u8(b23, mask), vdupq_n_u8(0x10));
}

static int32_t hik_block32_bytes_neon(int32_t type) {
    switch (type) {
    case HIK_TYPE_Q8_0: return 34;
    case HIK_TYPE_Q4_0: case HIK_TYPE_IQ4_NL: return 18;
    case HIK_TYPE_Q5_0: return 22;
    case HIK_TYPE_Q5_1: return 24;
    default: return 0;
    }
}

/// 32 個のブロックの重みの整数(要素の番号の順．w0 が 0...15，w1 が 16...31)
HIK_INLINE void hik_neon_weights32(int32_t type, const uint8_t *p, int8x16_t *w0, int8x16_t *w1) {
    switch (type) {
    case HIK_TYPE_Q8_0:
        *w0 = vld1q_s8((const int8_t *)(p + 2));
        *w1 = vld1q_s8((const int8_t *)(p + 18));
        return;
    case HIK_TYPE_Q4_0: {
        const uint8x16_t bytes = vld1q_u8(p + 2);
        *w0 = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(bytes, vdupq_n_u8(0x0F))), vdupq_n_s8(8));
        *w1 = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(bytes, 4)), vdupq_n_s8(8));
        return;
    }
    case HIK_TYPE_IQ4_NL: {
        const uint8x16_t bytes = vld1q_u8(p + 2);
        const int8x16_t values = vld1q_s8(hik_iq4_values);
        *w0 = vqtbl1q_s8(values, vandq_u8(bytes, vdupq_n_u8(0x0F)));
        *w1 = vqtbl1q_s8(values, vshrq_n_u8(bytes, 4));
        return;
    }
    case HIK_TYPE_Q5_0:
    case HIK_TYPE_Q5_1: {
        const int header = type == HIK_TYPE_Q5_1 ? 4 : 2;
        uint8x16_t low_bits, high_bits;
        hik_neon_fifth_bits(p + header, &low_bits, &high_bits);
        const uint8x16_t bytes = vld1q_u8(p + header + 4);
        const uint8x16_t low = vorrq_u8(vandq_u8(bytes, vdupq_n_u8(0x0F)), low_bits);
        const uint8x16_t high = vorrq_u8(vshrq_n_u8(bytes, 4), high_bits);
        if (type == HIK_TYPE_Q5_1) {
            *w0 = vreinterpretq_s8_u8(low);
            *w1 = vreinterpretq_s8_u8(high);
        } else {
            *w0 = vsubq_s8(vreinterpretq_s8_u8(low), vdupq_n_s8(16));
            *w1 = vsubq_s8(vreinterpretq_s8_u8(high), vdupq_n_s8(16));
        }
        return;
    }
    default:
        *w0 = vdupq_n_s8(0);
        *w1 = vdupq_n_s8(0);
        return;
    }
}

// sdot を使わない版
#define HIK_NEON_ATTR
#define HIK_NEON_DOT16(A, B) hik_dot16((A), (B))
#define HIK_NEON_NAME(NAME) NAME##_plain
#include "kernels_neon_rows.h"
#undef HIK_NEON_ATTR
#undef HIK_NEON_DOT16
#undef HIK_NEON_NAME

// sdot を使う版(dotprod の属性を付けた関数の中だけで vdotq_s32 を使う)
#define HIK_NEON_ATTR HIK_DOTPROD
#define HIK_NEON_DOT16(A, B) vdotq_s32(vdupq_n_s32(0), (A), (B))
#define HIK_NEON_NAME(NAME) NAME##_dotprod
#include "kernels_neon_rows.h"
#undef HIK_NEON_ATTR
#undef HIK_NEON_DOT16
#undef HIK_NEON_NAME

int32_t hik_mul_mat_neon(int32_t type, const uint8_t *weights, size_t row_bytes, int32_t rows, int32_t columns, const void *activations,
                         int32_t tokens, float *output, int32_t output_stride, int32_t dotprod) {
    if (dotprod) return hik_mul_mat_neon_dotprod(type, weights, row_bytes, rows, columns, activations, tokens, output, output_stride);
    return hik_mul_mat_neon_plain(type, weights, row_bytes, rows, columns, activations, tokens, output, output_stride);
}

#endif
