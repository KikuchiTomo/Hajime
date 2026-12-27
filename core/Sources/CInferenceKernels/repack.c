// 重みを 8 行ずつ並べ替えた形(AVX2 の道の行列とベクトルの積で使う)．
//
// 8 行を 1 組にし，32 ビットのレーン r に行 r の 4 要素が来るように並べる．こうすると 8 ビットの積和(maddubs・madd)の結果のレーンが
// そのまま行になり，行ごとの整数の和を横に足さずに求められ，尺度も 8 行まとめて 1 回の FMA で掛けられる(ggml の repack の考え方)．
// 整数の和と，行ごとの FMA の順は並べ替える前と同じなので，結果はビット単位で同じ．
// 6 ビットの尺度は読み込みのときに取り出しておく．並べ替えたものは読み込みのときに 1 度だけ作り，推論の文脈で共有する
#include "kernels_internal.h"

/// q4_K の 8 行 × 256 個の組
typedef struct {
    float d[8];
    float dmin[8];
    /// 32 個ごとの尺度と最小値(6 ビット)．[32 個のブロック][行]
    uint8_t scales[8][8];
    uint8_t mins[8][8];
    /// [64 個の組 c][4 要素の組 i][行][4 バイト]．バイトの下位 4 ビットが要素 64c + 4i + k，上位 4 ビットが要素 64c + 32 + 4i + k
    uint8_t qs[4][8][8][4];
} hik_q4_K_x8;

/// q6_K の 8 行 × 256 個の組
typedef struct {
    float d[8];
    /// 16 個ごとの尺度．[16 個の組][行]
    int8_t scales[16][8];
    /// [4 要素の組][行][4 バイト]．値は 0...63(32 を引く前)
    uint8_t qs[64][8][4];
} hik_q6_K_x8;

size_t hik_repacked_bytes(int32_t type, int32_t rows, int32_t columns) {
    const size_t groups = (size_t)(rows + 7) / 8;
    const size_t blocks = (size_t)columns / 256;
    switch (type) {
    case HIK_TYPE_Q4_K: return groups * blocks * sizeof(hik_q4_K_x8);
    case HIK_TYPE_Q6_K: return groups * blocks * sizeof(hik_q6_K_x8);
    default: return 0;
    }
}

int32_t hik_repack(int32_t type, const uint8_t *weights, size_t row_bytes, int32_t rows, int32_t columns, void *output) {
    const int32_t groups = (rows + 7) / 8;
    const int32_t blocks = columns / 256;
    if (type == HIK_TYPE_Q4_K) {
        hik_q4_K_x8 *out = (hik_q4_K_x8 *)output;
        for (int32_t g = 0; g < groups; g++) {
            for (int32_t b = 0; b < blocks; b++) {
                hik_q4_K_x8 *x = out + (size_t)g * blocks + b;
                memset(x, 0, sizeof(*x));
                for (int r = 0; r < 8; r++) {
                    const int32_t row = g * 8 + r;
                    // 行の数が 8 の倍数でないときの端の行は 0(結果は使わない)
                    if (row >= rows) continue;
                    const uint8_t *p = weights + (size_t)row * row_bytes + (size_t)b * 144;
                    x->d[r] = hik_half_to_float(hik_load_u16(p));
                    x->dmin[r] = hik_half_to_float(hik_load_u16(p + 2));
                    for (int sub = 0; sub < 8; sub++) hik_q4_K_scale_min(sub, p + 4, &x->scales[sub][r], &x->mins[sub][r]);
                    for (int c = 0; c < 4; c++) {
                        for (int i = 0; i < 8; i++) memcpy(x->qs[c][i][r], p + 16 + c * 32 + i * 4, 4);
                    }
                }
            }
        }
        return 0;
    }
    if (type == HIK_TYPE_Q6_K) {
        hik_q6_K_x8 *out = (hik_q6_K_x8 *)output;
        for (int32_t g = 0; g < groups; g++) {
            for (int32_t b = 0; b < blocks; b++) {
                hik_q6_K_x8 *x = out + (size_t)g * blocks + b;
                memset(x, 0, sizeof(*x));
                for (int r = 0; r < 8; r++) {
                    const int32_t row = g * 8 + r;
                    if (row >= rows) continue;
                    const uint8_t *p = weights + (size_t)row * row_bytes + (size_t)b * 210;
                    x->d[r] = hik_half_to_float(hik_load_u16(p + 208));
                    for (int group = 0; group < 16; group++) x->scales[group][r] = (int8_t)p[192 + group];
                    // 要素の番号の順の 0...63 の値にする(ggml の dequantize_row_q6_K と同じ並び)
                    uint8_t values[256];
                    for (int half = 0; half < 2; half++) {
                        const uint8_t *ql = p + half * 64;
                        const uint8_t *qh = p + 128 + half * 32;
                        for (int i = 0; i < 32; i++) {
                            values[half * 128 + i] = (uint8_t)((ql[i] & 0x0F) | (((qh[i] >> 0) & 3) << 4));
                            values[half * 128 + 32 + i] = (uint8_t)((ql[i + 32] & 0x0F) | (((qh[i] >> 2) & 3) << 4));
                            values[half * 128 + 64 + i] = (uint8_t)((ql[i] >> 4) | (((qh[i] >> 4) & 3) << 4));
                            values[half * 128 + 96 + i] = (uint8_t)((ql[i + 32] >> 4) | (((qh[i] >> 6) & 3) << 4));
                        }
                    }
                    for (int i = 0; i < 64; i++) memcpy(x->qs[i][r], values + i * 4, 4);
                }
            }
        }
        return 0;
    }
    return -1;
}

#if HIK_X86
#include <immintrin.h>

#define HIK_AVX2 __attribute__((target("avx2,fma,f16c")))
#define HIK_INLINE static inline __attribute__((always_inline))

/// 8 行の 8 ビットの値を，32 ビットのレーン r に (値, 値) の 16 ビットの組として置く(madd で行ごとに掛けるため)
HIK_AVX2 HIK_INLINE __m256i hik_pairs_u8(const uint8_t *values) {
    const __m256i wide = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)values));
    return _mm256_or_si256(wide, _mm256_slli_epi32(wide, 16));
}

HIK_AVX2 HIK_INLINE __m256i hik_pairs_i8(const int8_t *values) {
    const __m256i wide = _mm256_cvtepi8_epi32(_mm_loadl_epi64((const __m128i *)values));
    return _mm256_or_si256(_mm256_and_si256(wide, _mm256_set1_epi32(0xFFFF)), _mm256_slli_epi32(wide, 16));
}

/// 8 行の 2 つの 8 ビットの値(a，b)を，レーン r に (a, b) の 16 ビットの組として置く
HIK_AVX2 HIK_INLINE __m256i hik_pairs_u8x2(const uint8_t *a, const uint8_t *b) {
    const __m256i low = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)a));
    const __m256i high = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)b));
    return _mm256_or_si256(low, _mm256_slli_epi32(high, 16));
}

HIK_AVX2 HIK_INLINE __m256i hik_pairs_i8x2(const int8_t *a, const int8_t *b) {
    const __m256i low = _mm256_and_si256(_mm256_cvtepi8_epi32(_mm_loadl_epi64((const __m128i *)a)), _mm256_set1_epi32(0xFFFF));
    const __m256i high = _mm256_cvtepi8_epi32(_mm_loadl_epi64((const __m128i *)b));
    return _mm256_or_si256(low, _mm256_slli_epi32(high, 16));
}

/// 4 バイトを 8 レーンに並べる
HIK_AVX2 HIK_INLINE __m256i hik_broadcast4(const int8_t *p) {
    int32_t value;
    memcpy(&value, p, 4);
    return _mm256_set1_epi32(value);
}

/// 2 つの 16 ビットの整数を 8 レーンに並べる(a が下)
HIK_AVX2 HIK_INLINE __m256i hik_broadcast_pair(int32_t a, int32_t b) {
    return _mm256_set1_epi32((int32_t)(((uint32_t)a & 0xFFFF) | ((uint32_t)b << 16)));
}

/// q4_K の 8 行の組と T 個(1...4)のトークン．sums・minimums は 8 行の足し先(トークンごと)
HIK_AVX2 HIK_INLINE void hik_q4_K_x8_tokens(const hik_q4_K_x8 *x, const hik_block_q8_K *const *act, int32_t blocks, int T,
                                            float *results /* [T][8] */) {
    __m256 sums[4], minimums[4];
    for (int t = 0; t < 4; t++) {
        sums[t] = _mm256_setzero_ps();
        minimums[t] = _mm256_setzero_ps();
    }
    const __m256i low_mask = _mm256_set1_epi8(0x0F);
    for (int32_t b = 0; b < blocks; b++, x++) {
        __m256i isum[4] = {_mm256_setzero_si256(), _mm256_setzero_si256(), _mm256_setzero_si256(), _mm256_setzero_si256()};
        for (int c = 0; c < 4; c++) {
            for (int part = 0; part < 2; part++) {
                // part 0 は下位 4 ビット(32 個のブロック 2c)，part 1 は上位 4 ビット(2c + 1)．積の組の和は 8 回足しても 16 ビットに収まる
                __m256i pairs[4] = {_mm256_setzero_si256(), _mm256_setzero_si256(), _mm256_setzero_si256(), _mm256_setzero_si256()};
                for (int i = 0; i < 8; i++) {
                    const __m256i bytes = _mm256_loadu_si256((const __m256i *)x->qs[c][i]);
                    const __m256i w = part == 0 ? _mm256_and_si256(bytes, low_mask) : _mm256_and_si256(_mm256_srli_epi16(bytes, 4), low_mask);
                    const int o = c * 64 + part * 32 + i * 4;
                    for (int t = 0; t < T; t++) pairs[t] = _mm256_add_epi16(pairs[t], _mm256_maddubs_epi16(w, hik_broadcast4(act[t][b].qs + o)));
                }
                const __m256i scale = hik_pairs_u8(x->scales[c * 2 + part]);
                for (int t = 0; t < T; t++) isum[t] = _mm256_add_epi32(isum[t], _mm256_madd_epi16(pairs[t], scale));
            }
        }
        const __m256 d = _mm256_loadu_ps(x->d), dmin = _mm256_loadu_ps(x->dmin);
        const __m256i m01 = hik_pairs_u8x2(x->mins[0], x->mins[1]), m23 = hik_pairs_u8x2(x->mins[2], x->mins[3]);
        const __m256i m45 = hik_pairs_u8x2(x->mins[4], x->mins[5]), m67 = hik_pairs_u8x2(x->mins[6], x->mins[7]);
        for (int t = 0; t < T; t++) {
            const hik_block_q8_K *block = act[t] + b;
            const int32_t *s = block->sums;
            __m256i imin = _mm256_madd_epi16(m01, hik_broadcast_pair(s[0], s[1]));
            imin = _mm256_add_epi32(imin, _mm256_madd_epi16(m23, hik_broadcast_pair(s[2], s[3])));
            imin = _mm256_add_epi32(imin, _mm256_madd_epi16(m45, hik_broadcast_pair(s[4], s[5])));
            imin = _mm256_add_epi32(imin, _mm256_madd_epi16(m67, hik_broadcast_pair(s[6], s[7])));
            const __m256 scale = _mm256_set1_ps(block->d);
            sums[t] = _mm256_fmadd_ps(_mm256_cvtepi32_ps(isum[t]), _mm256_mul_ps(d, scale), sums[t]);
            minimums[t] = _mm256_fmadd_ps(_mm256_cvtepi32_ps(imin), _mm256_mul_ps(dmin, scale), minimums[t]);
        }
    }
    for (int t = 0; t < T; t++) _mm256_storeu_ps(results + t * 8, _mm256_sub_ps(sums[t], minimums[t]));
}

/// q6_K の 8 行の組と T 個(1...4)のトークン
HIK_AVX2 HIK_INLINE void hik_q6_K_x8_tokens(const hik_q6_K_x8 *x, const hik_block_q8_K *const *act, int32_t blocks, int T,
                                            float *results) {
    __m256 sums[4];
    for (int t = 0; t < 4; t++) sums[t] = _mm256_setzero_ps();
    for (int32_t b = 0; b < blocks; b++, x++) {
        __m256i isum[4] = {_mm256_setzero_si256(), _mm256_setzero_si256(), _mm256_setzero_si256(), _mm256_setzero_si256()};
        for (int group = 0; group < 16; group++) {
            const __m256i scale = hik_pairs_i8(x->scales[group]);
            for (int half = 0; half < 2; half++) {
                // 4 要素 × 2 回の積の組の和は 16 ビットに収まる(2 × 2 × 63 × 127)
                const int step = group * 4 + half * 2;
                const __m256i w0 = _mm256_loadu_si256((const __m256i *)x->qs[step]);
                const __m256i w1 = _mm256_loadu_si256((const __m256i *)x->qs[step + 1]);
                for (int t = 0; t < T; t++) {
                    const int8_t *q8 = act[t][b].qs + step * 4;
                    const __m256i pairs = _mm256_add_epi16(_mm256_maddubs_epi16(w0, hik_broadcast4(q8)), _mm256_maddubs_epi16(w1, hik_broadcast4(q8 + 4)));
                    isum[t] = _mm256_add_epi32(isum[t], _mm256_madd_epi16(pairs, scale));
                }
            }
        }
        const __m256 d = _mm256_loadu_ps(x->d);
        for (int t = 0; t < T; t++) {
            const hik_block_q8_K *block = act[t] + b;
            // 値から 32 を引いた分: 32 × Σ(16 個ごとの尺度 × 活性の 16 個ごとの和)
            __m256i offset = _mm256_setzero_si256();
            for (int group = 0; group < 16; group += 2) {
                const __m256i scales = hik_pairs_i8x2(x->scales[group], x->scales[group + 1]);
                offset = _mm256_add_epi32(offset, _mm256_madd_epi16(scales, hik_broadcast_pair(block->sums16[group], block->sums16[group + 1])));
            }
            const __m256i total = _mm256_sub_epi32(isum[t], _mm256_slli_epi32(offset, 5));
            sums[t] = _mm256_fmadd_ps(_mm256_cvtepi32_ps(total), _mm256_mul_ps(d, _mm256_set1_ps(block->d)), sums[t]);
        }
    }
    for (int t = 0; t < T; t++) _mm256_storeu_ps(results + t * 8, sums[t]);
}

HIK_AVX2 int32_t hik_mul_mat_repacked(int32_t type, const void *packed, int32_t rows, int32_t columns, const void *activations,
                                      int32_t tokens, float *output, int32_t output_stride) {
    if (type != HIK_TYPE_Q4_K && type != HIK_TYPE_Q6_K) return -1;
    const int32_t blocks = columns / 256;
    const int32_t groups = (rows + 7) / 8;
    const hik_block_q8_K *a = (const hik_block_q8_K *)activations;
    // 重みを約 64 KB ずつの組の塊に分け，塊ごとにすべてのトークンの組を回す(重みは L2 に置いたまま，メモリから 1 度だけ読む)
    const size_t group_bytes = (type == HIK_TYPE_Q4_K ? sizeof(hik_q4_K_x8) : sizeof(hik_q6_K_x8)) * (size_t)blocks;
    int32_t block_groups = (int32_t)(65536 / group_bytes);
    if (block_groups < 1) block_groups = 1;
    for (int32_t first_group = 0; first_group < groups; first_group += block_groups) {
    const int32_t last_group = first_group + block_groups < groups ? first_group + block_groups : groups;
    for (int32_t t0 = 0; t0 < tokens; t0 += 4) {
        const int32_t count = tokens - t0 < 4 ? tokens - t0 : 4;
        const hik_block_q8_K *act[4];
        for (int t = 0; t < 4; t++) act[t] = a + (size_t)(t0 + (t < count ? t : count - 1)) * blocks;
        for (int32_t g = first_group; g < last_group; g++) {
            float results[4 * 8];
            if (type == HIK_TYPE_Q4_K) {
                const hik_q4_K_x8 *x = (const hik_q4_K_x8 *)packed + (size_t)g * blocks;
                switch (count) {
                case 4: hik_q4_K_x8_tokens(x, act, blocks, 4, results); break;
                case 3: hik_q4_K_x8_tokens(x, act, blocks, 3, results); break;
                case 2: hik_q4_K_x8_tokens(x, act, blocks, 2, results); break;
                default: hik_q4_K_x8_tokens(x, act, blocks, 1, results); break;
                }
            } else {
                const hik_q6_K_x8 *x = (const hik_q6_K_x8 *)packed + (size_t)g * blocks;
                switch (count) {
                case 4: hik_q6_K_x8_tokens(x, act, blocks, 4, results); break;
                case 3: hik_q6_K_x8_tokens(x, act, blocks, 3, results); break;
                case 2: hik_q6_K_x8_tokens(x, act, blocks, 2, results); break;
                default: hik_q6_K_x8_tokens(x, act, blocks, 1, results); break;
                }
            }
            const int32_t valid = rows - g * 8 < 8 ? rows - g * 8 : 8;
            for (int t = 0; t < count; t++) {
                float *out = output + (size_t)(t0 + t) * output_stride + g * 8;
                for (int r = 0; r < valid; r++) out[r] = results[t * 8 + r];
            }
        }
    }
    }
    return 0;
}
#else
int32_t hik_mul_mat_repacked(int32_t type, const void *packed, int32_t rows, int32_t columns, const void *activations,
                             int32_t tokens, float *output, int32_t output_stride) {
    (void)type; (void)packed; (void)rows; (void)columns; (void)activations; (void)tokens; (void)output; (void)output_stride;
    return -1;
}
#endif
