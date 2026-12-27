// AVX2 の道．関数ごとに target 属性で AVX2・FMA・F16C を使い，ほかの部分は汎用の命令のままにする(AVX2 の無い CPU では呼ばない)．
// 結果は汎用の道(kernels.c)とビット単位で同じにする:
// - 整数の和は 8 ビットの積和の命令(maddubs・madd)で求める．値は正確で，汎用の道の整数と同じ
// - 32 個のブロックの型: 32 ビットの 8 レーンはそれぞれ要素 4l...4l+3 の和で，汎用の道のレーンと同じ．尺度は FMA で掛けて足し，
//   最後の 8 つの和は ggml の hsum_float_8 と同じ順
// - K の型: 256 個の整数の和を 1 つにしてから，スカラーの FMA で足す(汎用の道の fmaf と同じ丸め)
// 1 行の重みを読んで広げたものを，4 つまでのトークンの活性と掛ける(重みを読む回数を減らす)
#include "kernels_internal.h"

#if HIK_X86
#include <immintrin.h>

#define HIK_AVX2 __attribute__((target("avx2,fma,f16c")))
#define HIK_INLINE static inline __attribute__((always_inline))

/// 半精度を単精度にする(F16C の命令．値は汎用の道の変換と同じ)
HIK_AVX2 HIK_INLINE float hik_f16(const uint8_t *p) {
    return _cvtsh_ss(hik_load_u16(p));
}

HIK_AVX2 HIK_INLINE float hik_hsum_ps(__m256 x) {
    __m128 r = _mm_add_ps(_mm256_extractf128_ps(x, 1), _mm256_castps256_ps128(x));
    r = _mm_add_ps(r, _mm_movehl_ps(r, r));
    r = _mm_add_ss(r, _mm_movehdup_ps(r));
    return _mm_cvtss_f32(r);
}

HIK_AVX2 HIK_INLINE int32_t hik_hsum_epi32(__m256i x) {
    __m128i r = _mm_add_epi32(_mm256_extracti128_si256(x, 1), _mm256_castsi256_si128(x));
    r = _mm_add_epi32(r, _mm_unpackhi_epi64(r, r));
    r = _mm_add_epi32(r, _mm_shuffle_epi32(r, 1));
    return _mm_cvtsi128_si32(r);
}

/// 16 バイトに詰めた 4 ビットの値を 32 バイトにする(前の 16 バイトが下位 4 ビット，後ろの 16 バイトが上位 4 ビット．要素の番号の順)
HIK_AVX2 HIK_INLINE __m256i hik_nibbles32(const uint8_t *p) {
    const __m128i bytes = _mm_loadu_si128((const __m128i *)p);
    const __m256i both = _mm256_set_m128i(_mm_srli_epi16(bytes, 4), bytes);
    return _mm256_and_si256(both, _mm256_set1_epi8(0x0F));
}

/// 32 ビットの値の各ビットを，そのビットが立っていれば 0xFF のバイトにする(ggml の bytes_from_bits_32)
HIK_AVX2 HIK_INLINE __m256i hik_bits32(const uint8_t *p) {
    uint32_t bits;
    memcpy(&bits, p, 4);
    const __m256i shuffle = _mm256_set_epi64x(0x0303030303030303, 0x0202020202020202, 0x0101010101010101, 0x0000000000000000);
    __m256i bytes = _mm256_shuffle_epi8(_mm256_set1_epi32((int)bits), shuffle);
    bytes = _mm256_or_si256(bytes, _mm256_set1_epi64x(0x7fbfdfeff7fbfdfe));
    return _mm256_cmpeq_epi8(bytes, _mm256_set1_epi64x(-1));
}

/// 32 個のブロックの重みの整数(要素の番号の順)
HIK_AVX2 HIK_INLINE __m256i hik_weights32(int32_t type, const uint8_t *p) {
    switch (type) {
    case HIK_TYPE_Q8_0:
        return _mm256_loadu_si256((const __m256i *)(p + 2));
    case HIK_TYPE_Q4_0:
        return _mm256_sub_epi8(hik_nibbles32(p + 2), _mm256_set1_epi8(8));
    case HIK_TYPE_IQ4_NL: {
        const __m128i values = _mm_loadu_si128((const __m128i *)hik_iq4_values);
        return _mm256_shuffle_epi8(_mm256_set_m128i(values, values), hik_nibbles32(p + 2));
    }
    case HIK_TYPE_Q5_0: {
        // 5 ビット目が立っていなければ 0xF0 を足す(4 ビットの値 - 16 を 8 ビットの符号付きで表す)
        const __m256i high = _mm256_andnot_si256(hik_bits32(p + 2), _mm256_set1_epi8((char)0xF0));
        return _mm256_or_si256(hik_nibbles32(p + 6), high);
    }
    case HIK_TYPE_Q5_1: {
        const __m256i high = _mm256_and_si256(hik_bits32(p + 4), _mm256_set1_epi8(0x10));
        return _mm256_or_si256(hik_nibbles32(p + 8), high);
    }
    default:
        return _mm256_setzero_si256();
    }
}

static int32_t hik_block32_bytes_avx2(int32_t type) {
    switch (type) {
    case HIK_TYPE_Q8_0: return 34;
    case HIK_TYPE_Q4_0: case HIK_TYPE_IQ4_NL: return 18;
    case HIK_TYPE_Q5_0: return 22;
    case HIK_TYPE_Q5_1: return 24;
    default: return 0;
    }
}

/// 32 個のブロックの型の 1 行と T 個のトークン
HIK_AVX2 HIK_INLINE void hik_block32_row(int32_t type, const uint8_t *row, const hik_block_q8_0 *a, int32_t blocks, int T,
                                         float *output, int32_t output_stride) {
    const int32_t bytes = hik_block32_bytes_avx2(type);
    const __m256i ones = _mm256_set1_epi16(1);
    __m256 acc[4] = {_mm256_setzero_ps(), _mm256_setzero_ps(), _mm256_setzero_ps(), _mm256_setzero_ps()};
    // q5_1 は重みが 0 以上なので，符号の付け替え(|w| と sign(a, w) の積)をしない
    const int signed_weights = type != HIK_TYPE_Q5_1;
    for (int32_t b = 0; b < blocks; b++) {
        const uint8_t *p = row + b * bytes;
        // 尺度の積 d × 活性の尺度は 8 レーンで求める(どのレーンも同じ積なので，1 つずつ掛けたのと同じ値)
        const __m256 d = _mm256_set1_ps(hik_f16(p));
        const __m256i w = hik_weights32(type, p);
        const __m256i aw = signed_weights ? _mm256_sign_epi8(w, w) : w;
        for (int t = 0; t < T; t++) {
            const hik_block_q8_0 *block = a + (size_t)t * blocks + b;
            const __m256i y = _mm256_loadu_si256((const __m256i *)block->qs);
            const __m256i sy = signed_weights ? _mm256_sign_epi8(y, w) : y;
            const __m256i lanes = _mm256_madd_epi16(_mm256_maddubs_epi16(aw, sy), ones);
            acc[t] = _mm256_fmadd_ps(_mm256_cvtepi32_ps(lanes), _mm256_mul_ps(d, _mm256_broadcast_ss(&block->d)), acc[t]);
        }
    }
    for (int t = 0; t < T; t++) {
        float result = hik_hsum_ps(acc[t]);
        if (type == HIK_TYPE_Q5_1) {
            for (int32_t b = 0; b < blocks; b++) {
                const float m = hik_f16(row + b * bytes + 2);
                result = result + m * a[(size_t)t * blocks + b].s;
            }
        }
        output[(size_t)t * output_stride] = result;
    }
}

/// 32 個のブロックの型の 1 行と 4 つのトークン．scales4[b] はブロック b の 4 つのトークンの活性の尺度．
/// 重みの尺度 × 活性の尺度は 4 レーンで 1 回に掛け，レーンを広げて使う(積は 1 つずつ掛けたのと同じ値)
HIK_AVX2 HIK_INLINE void hik_block32_row4(int32_t type, const uint8_t *row, const hik_block_q8_0 *const *act, const float *scales4,
                                          int32_t blocks, float *results) {
    const int32_t bytes = hik_block32_bytes_avx2(type);
    const __m256i ones = _mm256_set1_epi16(1);
    __m256 acc0 = _mm256_setzero_ps(), acc1 = _mm256_setzero_ps(), acc2 = _mm256_setzero_ps(), acc3 = _mm256_setzero_ps();
    const int signed_weights = type != HIK_TYPE_Q5_1;
    for (int32_t b = 0; b < blocks; b++) {
        const uint8_t *p = row + b * bytes;
        const __m128 s4 = _mm_mul_ps(_mm_set1_ps(hik_f16(p)), _mm_loadu_ps(scales4 + b * 4));
        const __m256i w = hik_weights32(type, p);
        const __m256i aw = signed_weights ? _mm256_sign_epi8(w, w) : w;
#define HIK_BLOCK32_TOKEN(ACC, T, SCALE)                                                                                         \
        {                                                                                                                        \
            const __m256i y = _mm256_loadu_si256((const __m256i *)act[T][b].qs);                                                 \
            const __m256i sy = signed_weights ? _mm256_sign_epi8(y, w) : y;                                                      \
            const __m256i lanes = _mm256_madd_epi16(_mm256_maddubs_epi16(aw, sy), ones);                                         \
            ACC = _mm256_fmadd_ps(_mm256_cvtepi32_ps(lanes), SCALE, ACC);                                                        \
        }
        HIK_BLOCK32_TOKEN(acc0, 0, _mm256_broadcastss_ps(s4))
        HIK_BLOCK32_TOKEN(acc1, 1, _mm256_broadcastss_ps(_mm_shuffle_ps(s4, s4, 0x55)))
        HIK_BLOCK32_TOKEN(acc2, 2, _mm256_broadcastss_ps(_mm_shuffle_ps(s4, s4, 0xAA)))
        HIK_BLOCK32_TOKEN(acc3, 3, _mm256_broadcastss_ps(_mm_shuffle_ps(s4, s4, 0xFF)))
#undef HIK_BLOCK32_TOKEN
    }
    results[0] = hik_hsum_ps(acc0);
    results[1] = hik_hsum_ps(acc1);
    results[2] = hik_hsum_ps(acc2);
    results[3] = hik_hsum_ps(acc3);
    if (type == HIK_TYPE_Q5_1) {
        for (int t = 0; t < 4; t++) {
            for (int32_t b = 0; b < blocks; b++) results[t] = results[t] + hik_f16(row + b * bytes + 2) * act[t][b].s;
        }
    }
}

/// q4_K の 1 行と T 個のトークン．256 個ごとに，尺度の項と最小値の項の整数の和を 8 レーンで求め，まとめて 1 つずつにする
HIK_AVX2 HIK_INLINE void hik_q4_K_row(const uint8_t *row, const hik_block_q8_K *a, int32_t blocks, int T, float *output,
                                      int32_t output_stride) {
    float sums[4] = {0, 0, 0, 0}, minimums[4] = {0, 0, 0, 0};
    const __m256i low_mask = _mm256_set1_epi8(0x0F);
    for (int32_t b = 0; b < blocks; b++) {
        const uint8_t *p = row + b * 144;
        const float d = hik_f16(p);
        const float dmin = hik_f16(p + 2);
        // 6 ビットの尺度と最小値を 8 個ずつのバイトにする(ggml の utmp の手順．hik_q4_K_scale_min と同じ値)
        uint32_t packed[4];
        memcpy(packed, p + 4, 12);
        packed[3] = ((packed[2] >> 4) & 0x0f0f0f0f) | (((packed[1] >> 6) & 0x03030303) << 4);
        const uint32_t middle = packed[1] & 0x3f3f3f3f;
        packed[1] = (packed[2] & 0x0f0f0f0f) | (((packed[0] >> 6) & 0x03030303) << 4);
        packed[2] = middle;
        packed[0] &= 0x3f3f3f3f;
        const uint8_t *scales = (const uint8_t *)&packed[0];
        const __m256i mins = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)&packed[2]));
        __m256i isum[4] = {_mm256_setzero_si256(), _mm256_setzero_si256(), _mm256_setzero_si256(), _mm256_setzero_si256()};
        for (int chunk = 0; chunk < 4; chunk++) {
            const __m256i q4 = _mm256_loadu_si256((const __m256i *)(p + 16 + chunk * 32));
            const __m256i low = _mm256_and_si256(q4, low_mask);
            const __m256i high = _mm256_and_si256(_mm256_srli_epi16(q4, 4), low_mask);
            const __m256i low_scale = _mm256_set1_epi16(scales[chunk * 2]);
            const __m256i high_scale = _mm256_set1_epi16(scales[chunk * 2 + 1]);
            for (int t = 0; t < T; t++) {
                const int8_t *q8 = a[(size_t)t * blocks + b].qs + chunk * 64;
                const __m256i a0 = _mm256_loadu_si256((const __m256i *)q8);
                const __m256i a1 = _mm256_loadu_si256((const __m256i *)(q8 + 32));
                const __m256i p0 = _mm256_madd_epi16(_mm256_maddubs_epi16(low, a0), low_scale);
                const __m256i p1 = _mm256_madd_epi16(_mm256_maddubs_epi16(high, a1), high_scale);
                isum[t] = _mm256_add_epi32(isum[t], _mm256_add_epi32(p0, p1));
            }
        }
        for (int t = 0; t < T; t++) {
            const hik_block_q8_K *block = a + (size_t)t * blocks + b;
            const __m256i imin = _mm256_mullo_epi32(mins, _mm256_loadu_si256((const __m256i *)block->sums));
            // 2 つの和を同時に: 下のレーンに尺度の項，その次に最小値の項
            __m256i h = _mm256_hadd_epi32(isum[t], imin);
            h = _mm256_hadd_epi32(h, h);
            const __m128i totals = _mm_add_epi32(_mm256_castsi256_si128(h), _mm256_extracti128_si256(h, 1));
            sums[t] = fmaf((float)_mm_cvtsi128_si32(totals), d * block->d, sums[t]);
            minimums[t] = fmaf((float)_mm_extract_epi32(totals, 1), dmin * block->d, minimums[t]);
        }
    }
    for (int t = 0; t < T; t++) output[(size_t)t * output_stride] = sums[t] - minimums[t];
}

/// q6_K の 1 行と T 個のトークン
HIK_AVX2 HIK_INLINE void hik_q6_K_row(const uint8_t *row, const hik_block_q8_K *a, int32_t blocks, int T, float *output,
                                      int32_t output_stride) {
    float sums[4] = {0, 0, 0, 0};
    const __m256i low_mask = _mm256_set1_epi8(0x0F);
    const __m256i two_bits = _mm256_set1_epi8(3);
    for (int32_t b = 0; b < blocks; b++) {
        const uint8_t *p = row + b * 210;
        const float d = hik_f16(p + 208);
        __m256i isum[4] = {_mm256_setzero_si256(), _mm256_setzero_si256(), _mm256_setzero_si256(), _mm256_setzero_si256()};
        for (int half = 0; half < 2; half++) {
            const __m256i ql0 = _mm256_loadu_si256((const __m256i *)(p + half * 64));
            const __m256i ql1 = _mm256_loadu_si256((const __m256i *)(p + half * 64 + 32));
            const __m256i qh = _mm256_loadu_si256((const __m256i *)(p + 128 + half * 32));
            // 128 個は 32 個ずつ 4 つ．値は 0...63(32 を引く前)
            __m256i q[4];
            q[0] = _mm256_or_si256(_mm256_and_si256(ql0, low_mask), _mm256_slli_epi16(_mm256_and_si256(qh, two_bits), 4));
            q[1] = _mm256_or_si256(_mm256_and_si256(ql1, low_mask),
                                   _mm256_slli_epi16(_mm256_and_si256(_mm256_srli_epi16(qh, 2), two_bits), 4));
            q[2] = _mm256_or_si256(_mm256_and_si256(_mm256_srli_epi16(ql0, 4), low_mask),
                                   _mm256_slli_epi16(_mm256_and_si256(_mm256_srli_epi16(qh, 4), two_bits), 4));
            q[3] = _mm256_or_si256(_mm256_and_si256(_mm256_srli_epi16(ql1, 4), low_mask),
                                   _mm256_slli_epi16(_mm256_and_si256(_mm256_srli_epi16(qh, 6), two_bits), 4));
            const int8_t *scales = (const int8_t *)(p + 192 + half * 8);
            for (int part = 0; part < 4; part++) {
                // 前の 16 個(下の 128 ビット)と後ろの 16 個(上の 128 ビット)で尺度が違う
                const __m256i scale = _mm256_set_m128i(_mm_set1_epi16(scales[part * 2 + 1]), _mm_set1_epi16(scales[part * 2]));
                for (int t = 0; t < T; t++) {
                    const __m256i y = _mm256_loadu_si256((const __m256i *)(a[(size_t)t * blocks + b].qs + half * 128 + part * 32));
                    isum[t] = _mm256_add_epi32(isum[t], _mm256_madd_epi16(_mm256_maddubs_epi16(q[part], y), scale));
                }
            }
        }
        // 値から 32 を引いた分: 32 × Σ(16 個ごとの尺度 × 活性の 16 個ごとの和)
        const __m256i all_scales = _mm256_cvtepi8_epi16(_mm_loadu_si128((const __m128i *)(p + 192)));
        for (int t = 0; t < T; t++) {
            const hik_block_q8_K *block = a + (size_t)t * blocks + b;
            const __m256i offset = _mm256_slli_epi32(_mm256_madd_epi16(all_scales, _mm256_loadu_si256((const __m256i *)block->sums16)), 5);
            sums[t] = fmaf((float)hik_hsum_epi32(_mm256_sub_epi32(isum[t], offset)), d * block->d, sums[t]);
        }
    }
    for (int t = 0; t < T; t++) output[(size_t)t * output_stride] = sums[t];
}

/// 4 つのトークンの 8 レーンの整数の和を，まとめて 1 つずつにする(下から トークン 0...3)
HIK_AVX2 HIK_INLINE __m128i hik_hsum4_epi32(__m256i a, __m256i b, __m256i c, __m256i d) {
    const __m256i h = _mm256_hadd_epi32(_mm256_hadd_epi32(a, b), _mm256_hadd_epi32(c, d));
    return _mm_add_epi32(_mm256_castsi256_si128(h), _mm256_extracti128_si256(h, 1));
}

/// q4_K の 1 行と 4 つのトークン(act[t] はトークン t のブロックの並び)．尺度は 4 つのトークンを 1 回の 4 レーンの FMA で掛けて足す
/// (レーンごとの FMA なので，1 つずつの fmaf と同じ値)
HIK_AVX2 HIK_INLINE void hik_q4_K_row4(const uint8_t *row, const hik_block_q8_K *const *act, int32_t blocks, float *results) {
    __m128 sums = _mm_setzero_ps(), minimums = _mm_setzero_ps();
    const __m256i low_mask = _mm256_set1_epi8(0x0F);
    for (int32_t b = 0; b < blocks; b++) {
        const uint8_t *p = row + b * 144;
        const float d = hik_f16(p);
        const float dmin = hik_f16(p + 2);
        uint32_t packed[4];
        memcpy(packed, p + 4, 12);
        packed[3] = ((packed[2] >> 4) & 0x0f0f0f0f) | (((packed[1] >> 6) & 0x03030303) << 4);
        const uint32_t middle = packed[1] & 0x3f3f3f3f;
        packed[1] = (packed[2] & 0x0f0f0f0f) | (((packed[0] >> 6) & 0x03030303) << 4);
        packed[2] = middle;
        packed[0] &= 0x3f3f3f3f;
        const uint8_t *scales = (const uint8_t *)&packed[0];
        const __m256i mins = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)&packed[2]));
        const int8_t *q0 = act[0][b].qs, *q1 = act[1][b].qs, *q2 = act[2][b].qs, *q3 = act[3][b].qs;
        __m256i i0 = _mm256_setzero_si256(), i1 = _mm256_setzero_si256(), i2 = _mm256_setzero_si256(), i3 = _mm256_setzero_si256();
        for (int chunk = 0; chunk < 4; chunk++) {
            const __m256i q4 = _mm256_loadu_si256((const __m256i *)(p + 16 + chunk * 32));
            const __m256i low = _mm256_and_si256(q4, low_mask);
            const __m256i high = _mm256_and_si256(_mm256_srli_epi16(q4, 4), low_mask);
            const __m256i ls = _mm256_set1_epi16(scales[chunk * 2]);
            const __m256i hs = _mm256_set1_epi16(scales[chunk * 2 + 1]);
            const int o = chunk * 64;
#define HIK_Q4_K_TOKEN(ACC, Q) \
            ACC = _mm256_add_epi32(ACC, _mm256_add_epi32( \
                _mm256_madd_epi16(_mm256_maddubs_epi16(low, _mm256_loadu_si256((const __m256i *)(Q + o))), ls), \
                _mm256_madd_epi16(_mm256_maddubs_epi16(high, _mm256_loadu_si256((const __m256i *)(Q + o + 32))), hs)))
            HIK_Q4_K_TOKEN(i0, q0);
            HIK_Q4_K_TOKEN(i1, q1);
            HIK_Q4_K_TOKEN(i2, q2);
            HIK_Q4_K_TOKEN(i3, q3);
#undef HIK_Q4_K_TOKEN
        }
        const __m128i totals = hik_hsum4_epi32(i0, i1, i2, i3);
        const __m128i minimum_totals = hik_hsum4_epi32(
            _mm256_mullo_epi32(mins, _mm256_loadu_si256((const __m256i *)act[0][b].sums)),
            _mm256_mullo_epi32(mins, _mm256_loadu_si256((const __m256i *)act[1][b].sums)),
            _mm256_mullo_epi32(mins, _mm256_loadu_si256((const __m256i *)act[2][b].sums)),
            _mm256_mullo_epi32(mins, _mm256_loadu_si256((const __m256i *)act[3][b].sums)));
        const __m128 activation_scales = _mm_set_ps(act[3][b].d, act[2][b].d, act[1][b].d, act[0][b].d);
        sums = _mm_fmadd_ps(_mm_cvtepi32_ps(totals), _mm_mul_ps(_mm_set1_ps(d), activation_scales), sums);
        minimums = _mm_fmadd_ps(_mm_cvtepi32_ps(minimum_totals), _mm_mul_ps(_mm_set1_ps(dmin), activation_scales), minimums);
    }
    _mm_storeu_ps(results, _mm_sub_ps(sums, minimums));
}

/// q6_K の 1 行と 4 つのトークン
HIK_AVX2 HIK_INLINE void hik_q6_K_row4(const uint8_t *row, const hik_block_q8_K *const *act, int32_t blocks, float *results) {
    __m128 sums = _mm_setzero_ps();
    const __m256i low_mask = _mm256_set1_epi8(0x0F);
    const __m256i two_bits = _mm256_set1_epi8(3);
    for (int32_t b = 0; b < blocks; b++) {
        const uint8_t *p = row + b * 210;
        const float d = hik_f16(p + 208);
        __m256i i0 = _mm256_setzero_si256(), i1 = _mm256_setzero_si256(), i2 = _mm256_setzero_si256(), i3 = _mm256_setzero_si256();
        for (int half = 0; half < 2; half++) {
            const __m256i ql0 = _mm256_loadu_si256((const __m256i *)(p + half * 64));
            const __m256i ql1 = _mm256_loadu_si256((const __m256i *)(p + half * 64 + 32));
            const __m256i qh = _mm256_loadu_si256((const __m256i *)(p + 128 + half * 32));
            __m256i q[4];
            q[0] = _mm256_or_si256(_mm256_and_si256(ql0, low_mask), _mm256_slli_epi16(_mm256_and_si256(qh, two_bits), 4));
            q[1] = _mm256_or_si256(_mm256_and_si256(ql1, low_mask),
                                   _mm256_slli_epi16(_mm256_and_si256(_mm256_srli_epi16(qh, 2), two_bits), 4));
            q[2] = _mm256_or_si256(_mm256_and_si256(_mm256_srli_epi16(ql0, 4), low_mask),
                                   _mm256_slli_epi16(_mm256_and_si256(_mm256_srli_epi16(qh, 4), two_bits), 4));
            q[3] = _mm256_or_si256(_mm256_and_si256(_mm256_srli_epi16(ql1, 4), low_mask),
                                   _mm256_slli_epi16(_mm256_and_si256(_mm256_srli_epi16(qh, 6), two_bits), 4));
            const int8_t *scales = (const int8_t *)(p + 192 + half * 8);
            for (int part = 0; part < 4; part++) {
                const __m256i scale = _mm256_set_m128i(_mm_set1_epi16(scales[part * 2 + 1]), _mm_set1_epi16(scales[part * 2]));
                const int o = half * 128 + part * 32;
#define HIK_Q6_K_TOKEN(ACC, T) \
                ACC = _mm256_add_epi32(ACC, _mm256_madd_epi16( \
                    _mm256_maddubs_epi16(q[part], _mm256_loadu_si256((const __m256i *)(act[T][b].qs + o))), scale))
                HIK_Q6_K_TOKEN(i0, 0);
                HIK_Q6_K_TOKEN(i1, 1);
                HIK_Q6_K_TOKEN(i2, 2);
                HIK_Q6_K_TOKEN(i3, 3);
#undef HIK_Q6_K_TOKEN
            }
        }
        const __m256i all_scales = _mm256_cvtepi8_epi16(_mm_loadu_si128((const __m128i *)(p + 192)));
#define HIK_Q6_K_OFFSET(ACC, T) \
        _mm256_sub_epi32(ACC, _mm256_slli_epi32(_mm256_madd_epi16(all_scales, _mm256_loadu_si256((const __m256i *)act[T][b].sums16)), 5))
        const __m128i totals = hik_hsum4_epi32(HIK_Q6_K_OFFSET(i0, 0), HIK_Q6_K_OFFSET(i1, 1), HIK_Q6_K_OFFSET(i2, 2), HIK_Q6_K_OFFSET(i3, 3));
#undef HIK_Q6_K_OFFSET
        const __m128 activation_scales = _mm_set_ps(act[3][b].d, act[2][b].d, act[1][b].d, act[0][b].d);
        sums = _mm_fmadd_ps(_mm_cvtepi32_ps(totals), _mm_mul_ps(_mm_set1_ps(d), activation_scales), sums);
    }
    _mm_storeu_ps(results, sums);
}

/// 重みを約 64 KB ずつの行の塊に分け，塊ごとにすべてのトークンの組を回す(重みは L2 に置いたまま，メモリから 1 度だけ読む)
#define HIK_FOR_ROW_BLOCKS(ROW_BYTES)                                                                                             \
    {                                                                                                                              \
        int32_t block_rows = (int32_t)(65536 / (ROW_BYTES));                                                                       \
        if (block_rows < 8) block_rows = 8;                                                                                        \
        for (int32_t first_row = 0; first_row < rows; first_row += block_rows) {                                                   \
            const int32_t last_row = first_row + block_rows < rows ? first_row + block_rows : rows;
#define HIK_END_ROW_BLOCKS                                                                                                         \
        }                                                                                                                          \
    }

/// トークンを 4 つずつに分け，それぞれで重みのすべての行を回す(4 つのトークンの活性は L1 に置いたまま)
#define HIK_FOR_TOKEN_GROUPS(BODY)                                                                                                 \
    for (int32_t t0 = 0; t0 < tokens; t0 += 4) {                                                                                   \
        const int32_t count = tokens - t0 < 4 ? tokens - t0 : 4;                                                                   \
        for (int32_t r = 0; r < rows; r++) {                                                                                       \
            const uint8_t *row = weights + (size_t)r * row_bytes;                                                                  \
            float *out = output + (size_t)t0 * output_stride + r;                                                                  \
            switch (count) {                                                                                                       \
            case 4: BODY(4); break;                                                                                                \
            case 3: BODY(3); break;                                                                                                \
            case 2: BODY(2); break;                                                                                                \
            default: BODY(1); break;                                                                                               \
            }                                                                                                                      \
        }                                                                                                                          \
    }

HIK_AVX2 int32_t hik_mul_mat_avx2(int32_t type, const uint8_t *weights, size_t row_bytes, int32_t rows, int32_t columns,
                                  const void *activations, int32_t tokens, float *output, int32_t output_stride) {
    if (type == HIK_TYPE_Q4_K || type == HIK_TYPE_Q6_K) {
        const int32_t blocks = columns / 256;
        const hik_block_q8_K *a = (const hik_block_q8_K *)activations;
        HIK_FOR_ROW_BLOCKS(row_bytes)
        for (int32_t t0 = 0; t0 < tokens; t0 += 4) {
            const int32_t count = tokens - t0 < 4 ? tokens - t0 : 4;
            if (count == 1) {
                for (int32_t r = first_row; r < last_row; r++) {
                    const uint8_t *row = weights + (size_t)r * row_bytes;
                    float *out = output + (size_t)t0 * output_stride + r;
                    if (type == HIK_TYPE_Q4_K) hik_q4_K_row(row, a + (size_t)t0 * blocks, blocks, 1, out, output_stride);
                    else hik_q6_K_row(row, a + (size_t)t0 * blocks, blocks, 1, out, output_stride);
                }
                continue;
            }
            // 4 つに満たない組は最後のトークンを繰り返して計算し，その分の結果は捨てる
            const hik_block_q8_K *act[4];
            for (int t = 0; t < 4; t++) act[t] = a + (size_t)(t0 + (t < count ? t : count - 1)) * blocks;
            for (int32_t r = first_row; r < last_row; r++) {
                const uint8_t *row = weights + (size_t)r * row_bytes;
                float results[4];
                if (type == HIK_TYPE_Q4_K) hik_q4_K_row4(row, act, blocks, results);
                else hik_q6_K_row4(row, act, blocks, results);
                for (int t = 0; t < count; t++) output[(size_t)(t0 + t) * output_stride + r] = results[t];
            }
        }
        HIK_END_ROW_BLOCKS
        return 0;
    }
    if (hik_block32_bytes_avx2(type) == 0) return -1;
    const int32_t blocks = columns / 32;
    const hik_block_q8_0 *a = (const hik_block_q8_0 *)activations;
    if (tokens >= 2 && blocks <= 256) {
        HIK_FOR_ROW_BLOCKS(row_bytes)
        for (int32_t t0 = 0; t0 < tokens; t0 += 4) {
            const int32_t count = tokens - t0 < 4 ? tokens - t0 : 4;
            if (count == 1) {
                for (int32_t r = first_row; r < last_row; r++) {
                    hik_block32_row(type, weights + (size_t)r * row_bytes, a + (size_t)t0 * blocks, blocks, 1,
                                    output + (size_t)t0 * output_stride + r, output_stride);
                }
                continue;
            }
            // 4 つに満たない組も 4 つの版で計算し(空きは最後のトークンを繰り返す)，その分の結果は捨てる
            const hik_block_q8_0 *act[4];
            for (int t = 0; t < 4; t++) act[t] = a + (size_t)(t0 + (t < count ? t : count - 1)) * blocks;
            float scales4[256 * 4];
            for (int32_t b = 0; b < blocks; b++) {
                for (int t = 0; t < 4; t++) scales4[b * 4 + t] = act[t][b].d;
            }
            for (int32_t r = first_row; r < last_row; r++) {
                float results[4];
                hik_block32_row4(type, weights + (size_t)r * row_bytes, act, scales4, blocks, results);
                for (int t = 0; t < count; t++) output[(size_t)(t0 + t) * output_stride + r] = results[t];
            }
        }
        HIK_END_ROW_BLOCKS
        return 0;
    }
#define HIK_BLOCK32(T) hik_block32_row(type, row, a + (size_t)t0 * blocks, blocks, T, out, output_stride)
    HIK_FOR_TOKEN_GROUPS(HIK_BLOCK32)
#undef HIK_BLOCK32
    return 0;
}

// MARK: - 注意(Swift の AttentionScratch.attendRows・汎用の道と同じ式を 8 レーンで)

/// 半精度(32 ビットのレーンの下の 16 ビット)を単精度にする(HalfLanes.floats と同じ式)
HIK_AVX2 HIK_INLINE __m256 hik_lanes_floats(__m256i halves) {
    const __m256 magnitude = _mm256_mul_ps(_mm256_castsi256_ps(_mm256_slli_epi32(_mm256_and_si256(halves, _mm256_set1_epi32(0x7FFF)), 13)),
                                           _mm256_set1_ps(0x1p112f));
    const __m256i sign = _mm256_slli_epi32(_mm256_and_si256(halves, _mm256_set1_epi32(0x8000)), 16);
    return _mm256_castsi256_ps(_mm256_or_si256(_mm256_castps_si256(magnitude), sign));
}

/// 半精度の精度に丸める(HalfLanes.rounded と同じ式)
HIK_AVX2 HIK_INLINE __m256 hik_lanes_round8(__m256 value) {
    const __m256i bits = _mm256_castps_si256(value);
    const __m256i sign = _mm256_and_si256(bits, _mm256_set1_epi32((int)0x80000000u));
    const __m256i magnitude = _mm256_and_si256(bits, _mm256_set1_epi32(0x7FFFFFFF));
    const __m256i odd = _mm256_and_si256(_mm256_srli_epi32(magnitude, 13), _mm256_set1_epi32(1));
    const __m256i normal = _mm256_and_si256(_mm256_add_epi32(_mm256_add_epi32(magnitude, _mm256_set1_epi32(0x0FFF)), odd),
                                            _mm256_set1_epi32((int)0xFFFFE000u));
    const __m256 half = _mm256_set1_ps(0.5f);
    const __m256i small = _mm256_castps_si256(_mm256_sub_ps(_mm256_add_ps(_mm256_castsi256_ps(magnitude), half), half));
    const __m256i is_small = _mm256_srai_epi32(_mm256_sub_epi32(magnitude, _mm256_set1_epi32(0x38800000)), 31);
    const __m256i chosen = _mm256_or_si256(_mm256_and_si256(small, is_small), _mm256_andnot_si256(is_small, normal));
    return _mm256_castsi256_ps(_mm256_or_si256(chosen, sign));
}

HIK_AVX2 void hik_attend_avx2(const float *query, const uint16_t *keys, const uint16_t *values, int32_t row_stride, int32_t head_count,
                              int32_t key_value_head_count, int32_t head_dim, float scale, int32_t prefix, const int32_t *extra,
                              int32_t extra_count, float *output) {
    const int32_t groups = head_dim / 16;
    const __m256i low16 = _mm256_set1_epi32(0xFFFF);
    __m256 qe[16], qo[16], ae[16], ao[16];
    for (int32_t head = 0; head < head_count; head++) {
        const float *q = query + head * head_dim;
        for (int32_t g = 0; g < groups; g++) {
            float even[8], odd[8];
            for (int i = 0; i < 8; i++) {
                even[i] = hik_round_to_half(q[g * 16 + i * 2]);
                odd[i] = hik_round_to_half(q[g * 16 + i * 2 + 1]);
            }
            qe[g] = _mm256_loadu_ps(even);
            qo[g] = _mm256_loadu_ps(odd);
            ae[g] = _mm256_setzero_ps();
            ao[g] = _mm256_setzero_ps();
        }
        const int32_t offset = head / (head_count / key_value_head_count) * head_dim;
        float maximum = -HIK_INFINITY, sum = 0;
        const int32_t cells = prefix + extra_count;
        for (int32_t order = 0; order < cells; order++) {
            const int32_t cell = order < prefix ? order : extra[order - prefix];
            const uint16_t *k = keys + (size_t)cell * row_stride + offset;
            __m256 products = _mm256_setzero_ps();
            for (int32_t g = 0; g < groups; g++) {
                // 16 個の半精度を 32 ビットの 8 レーンで読み，下の 16 ビットが偶数番，上の 16 ビットが奇数番
                const __m256i words = _mm256_loadu_si256((const __m256i *)(k + g * 16));
                const __m256 even = hik_lanes_floats(_mm256_and_si256(words, low16));
                const __m256 odd = hik_lanes_floats(_mm256_srli_epi32(words, 16));
                products = _mm256_add_ps(products, _mm256_add_ps(_mm256_mul_ps(even, qe[g]), _mm256_mul_ps(odd, qo[g])));
            }
            const float score = hik_hsum_ps(products) * scale;
            float shrink = 1, weight = 1;
            if (score > maximum) {
                shrink = expf(maximum - score);
                maximum = score;
                const __m256 factor = _mm256_set1_ps(shrink);
                for (int32_t g = 0; g < groups; g++) {
                    ae[g] = hik_lanes_round8(_mm256_mul_ps(ae[g], factor));
                    ao[g] = hik_lanes_round8(_mm256_mul_ps(ao[g], factor));
                }
            } else {
                weight = expf(score - maximum);
            }
            const uint16_t *v = values + (size_t)cell * row_stride + offset;
            const __m256 factor = _mm256_set1_ps(weight);
            for (int32_t g = 0; g < groups; g++) {
                const __m256i words = _mm256_loadu_si256((const __m256i *)(v + g * 16));
                ae[g] = hik_lanes_round8(_mm256_add_ps(ae[g], _mm256_mul_ps(hik_lanes_floats(_mm256_and_si256(words, low16)), factor)));
                ao[g] = hik_lanes_round8(_mm256_add_ps(ao[g], _mm256_mul_ps(hik_lanes_floats(_mm256_srli_epi32(words, 16)), factor)));
            }
            sum = sum * shrink + weight;
        }
        const float inverse = sum == 0 ? 0 : 1 / sum;
        float *target = output + head * head_dim;
        const __m256 factor = _mm256_set1_ps(inverse);
        for (int32_t g = 0; g < groups; g++) {
            float even[8], odd[8];
            _mm256_storeu_ps(even, _mm256_mul_ps(ae[g], factor));
            _mm256_storeu_ps(odd, _mm256_mul_ps(ao[g], factor));
            for (int i = 0; i < 8; i++) {
                target[g * 16 + i * 2] = even[i];
                target[g * 16 + i * 2 + 1] = odd[i];
            }
        }
    }
}

// MARK: - SiLU と指数関数(ggml の ggml_v_expf・ggml_v_silu の AVX2 の版を書き写したもの)

HIK_AVX2 HIK_INLINE __m256 hik_v_expf(__m256 x) {
    const __m256 r = _mm256_set1_ps(0x1.8p23f);
    const __m256 z = _mm256_fmadd_ps(x, _mm256_set1_ps(0x1.715476p+0f), r);
    const __m256 n = _mm256_sub_ps(z, r);
    const __m256 b = _mm256_fnmadd_ps(n, _mm256_set1_ps(0x1.7f7d1cp-20f), _mm256_fnmadd_ps(n, _mm256_set1_ps(0x1.62e4p-1f), x));
    const __m256i e = _mm256_slli_epi32(_mm256_castps_si256(z), 23);
    const __m256 k = _mm256_castsi256_ps(_mm256_add_epi32(e, _mm256_castps_si256(_mm256_set1_ps(1))));
    const __m256i c = _mm256_castps_si256(_mm256_cmp_ps(_mm256_andnot_ps(_mm256_set1_ps(-0.f), n), _mm256_set1_ps(126), _CMP_GT_OQ));
    const __m256 u = _mm256_mul_ps(b, b);
    const __m256 j = _mm256_fmadd_ps(
        _mm256_fmadd_ps(_mm256_fmadd_ps(_mm256_set1_ps(0x1.0e4020p-7f), b, _mm256_set1_ps(0x1.573e2ep-5f)), u,
                        _mm256_fmadd_ps(_mm256_set1_ps(0x1.555e66p-3f), b, _mm256_set1_ps(0x1.fffdb6p-2f))),
        u, _mm256_mul_ps(_mm256_set1_ps(0x1.ffffecp-1f), b));
    if (!_mm256_movemask_ps(_mm256_castsi256_ps(c))) return _mm256_fmadd_ps(j, k, k);
    const __m256i g = _mm256_and_si256(_mm256_castps_si256(_mm256_cmp_ps(n, _mm256_setzero_ps(), _CMP_LE_OQ)),
                                       _mm256_set1_epi32((int)0x82000000u));
    const __m256 s1 = _mm256_castsi256_ps(_mm256_add_epi32(g, _mm256_set1_epi32(0x7f000000)));
    const __m256 s2 = _mm256_castsi256_ps(_mm256_sub_epi32(e, g));
    const __m256i d = _mm256_castps_si256(_mm256_cmp_ps(_mm256_andnot_ps(_mm256_set1_ps(-0.f), n), _mm256_set1_ps(192), _CMP_GT_OQ));
    return _mm256_or_ps(
        _mm256_and_ps(_mm256_castsi256_ps(d), _mm256_mul_ps(s1, s1)),
        _mm256_andnot_ps(_mm256_castsi256_ps(d),
                         _mm256_or_ps(_mm256_and_ps(_mm256_castsi256_ps(c), _mm256_mul_ps(_mm256_fmadd_ps(s2, j, s2), s1)),
                                      _mm256_andnot_ps(_mm256_castsi256_ps(c), _mm256_fmadd_ps(k, j, k)))));
}

HIK_AVX2 void hik_silu_mul_avx2(float *gate, const float *up, int32_t n) {
    const __m256 one = _mm256_set1_ps(1);
    for (int32_t i = 0; i + 8 <= n; i += 8) {
        const __m256 x = _mm256_loadu_ps(gate + i);
        const __m256 e = hik_v_expf(_mm256_sub_ps(_mm256_setzero_ps(), x));
        const __m256 silu = _mm256_div_ps(x, _mm256_add_ps(one, e));
        _mm256_storeu_ps(gate + i, _mm256_mul_ps(silu, _mm256_loadu_ps(up + i)));
    }
}

/// F16C の命令で半精度にする(最も近い値へ，中間は偶数へ．無限大と非正規化数も汎用の道と同じ)
HIK_AVX2 void hik_to_halves_avx2(const float *x, uint16_t *y, int32_t n) {
    for (int32_t i = 0; i + 8 <= n; i += 8) {
        _mm_storeu_si128((__m128i *)(y + i), _mm256_cvtps_ph(_mm256_loadu_ps(x + i), _MM_FROUND_TO_NEAREST_INT | _MM_FROUND_NO_EXC));
    }
}

HIK_AVX2 void hik_exp_avx2(const float *x, float *y, int32_t n) {
    for (int32_t i = 0; i + 8 <= n; i += 8) _mm256_storeu_ps(y + i, hik_v_expf(_mm256_loadu_ps(x + i)));
}

#endif
