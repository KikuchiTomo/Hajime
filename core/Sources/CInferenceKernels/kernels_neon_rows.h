// NEON の道の行の内積と振り分け．kernels_neon.c が 2 回読み込み，sdot を使う版と使わない版を作る(この C のターゲットの中だけで使う)．
// 読み込む前に HIK_NEON_ATTR(関数の属性)・HIK_NEON_DOT16(16 個の 8 ビットの積の 4 要素ずつの和)・HIK_NEON_NAME(名前の後ろ)を決めておく

/// 32 個のブロックの型の 1 行と T 個のトークン
HIK_NEON_ATTR HIK_INLINE void HIK_NEON_NAME(hik_neon_block32_row)(int32_t type, const uint8_t *row, const hik_block_q8_0 *a, int32_t blocks, int T,
                                     float *output, int32_t output_stride) {
    const int32_t bytes = hik_block32_bytes_neon(type);
    float32x4_t lo[4], hi[4];
    for (int t = 0; t < 4; t++) {
        lo[t] = vdupq_n_f32(0);
        hi[t] = vdupq_n_f32(0);
    }
    for (int32_t b = 0; b < blocks; b++) {
        const uint8_t *p = row + b * bytes;
        const float d = hik_half_to_float(hik_load_u16(p));
        int8x16_t w0, w1;
        hik_neon_weights32(type, p, &w0, &w1);
        for (int t = 0; t < T; t++) {
            const hik_block_q8_0 *block = a + (size_t)t * blocks + b;
            const int32x4_t g0 = HIK_NEON_DOT16(w0, vld1q_s8(block->qs));
            const int32x4_t g1 = HIK_NEON_DOT16(w1, vld1q_s8(block->qs + 16));
            const float32x4_t scale = vdupq_n_f32(d * block->d);
            lo[t] = vfmaq_f32(lo[t], vcvtq_f32_s32(g0), scale);
            hi[t] = vfmaq_f32(hi[t], vcvtq_f32_s32(g1), scale);
        }
    }
    for (int t = 0; t < T; t++) {
        float result = hik_neon_sum8(lo[t], hi[t]);
        if (type == HIK_TYPE_Q5_1) {
            for (int32_t b = 0; b < blocks; b++) result = result + hik_half_to_float(hik_load_u16(row + b * bytes + 2)) * a[(size_t)t * blocks + b].s;
        }
        output[(size_t)t * output_stride] = result;
    }
}

/// q4_K の 1 行と T 個のトークン
HIK_NEON_ATTR HIK_INLINE void HIK_NEON_NAME(hik_neon_q4_K_row)(const uint8_t *row, const hik_block_q8_K *a, int32_t blocks, int T, float *output,
                                  int32_t output_stride) {
    float sums[4] = {0, 0, 0, 0}, minimums[4] = {0, 0, 0, 0};
    for (int32_t b = 0; b < blocks; b++) {
        const uint8_t *p = row + b * 144;
        const float d = hik_half_to_float(hik_load_u16(p));
        const float dmin = hik_half_to_float(hik_load_u16(p + 2));
        uint8_t scales[8], mins[8];
        for (int sub = 0; sub < 8; sub++) hik_q4_K_scale_min(sub, p + 4, &scales[sub], &mins[sub]);
        int32x4_t isum[4] = {vdupq_n_s32(0), vdupq_n_s32(0), vdupq_n_s32(0), vdupq_n_s32(0)};
        for (int chunk = 0; chunk < 4; chunk++) {
            const uint8x16_t q0 = vld1q_u8(p + 16 + chunk * 32);
            const uint8x16_t q1 = vld1q_u8(p + 32 + chunk * 32);
            const int8x16_t l0 = vreinterpretq_s8_u8(vandq_u8(q0, vdupq_n_u8(0x0F))), l1 = vreinterpretq_s8_u8(vandq_u8(q1, vdupq_n_u8(0x0F)));
            const int8x16_t h0 = vreinterpretq_s8_u8(vshrq_n_u8(q0, 4)), h1 = vreinterpretq_s8_u8(vshrq_n_u8(q1, 4));
            for (int t = 0; t < T; t++) {
                const int8_t *q8 = a[(size_t)t * blocks + b].qs + chunk * 64;
                const int32x4_t low = vaddq_s32(HIK_NEON_DOT16(l0, vld1q_s8(q8)), HIK_NEON_DOT16(l1, vld1q_s8(q8 + 16)));
                const int32x4_t high = vaddq_s32(HIK_NEON_DOT16(h0, vld1q_s8(q8 + 32)), HIK_NEON_DOT16(h1, vld1q_s8(q8 + 48)));
                isum[t] = vmlaq_n_s32(vmlaq_n_s32(isum[t], low, scales[chunk * 2]), high, scales[chunk * 2 + 1]);
            }
        }
        for (int t = 0; t < T; t++) {
            const hik_block_q8_K *block = a + (size_t)t * blocks + b;
            int32_t imin = 0;
            for (int sub = 0; sub < 8; sub++) imin += (int32_t)mins[sub] * block->sums[sub];
            sums[t] = fmaf((float)vaddvq_s32(isum[t]), d * block->d, sums[t]);
            minimums[t] = fmaf((float)imin, dmin * block->d, minimums[t]);
        }
    }
    for (int t = 0; t < T; t++) output[(size_t)t * output_stride] = sums[t] - minimums[t];
}

/// q6_K の 1 行と T 個のトークン
HIK_NEON_ATTR HIK_INLINE void HIK_NEON_NAME(hik_neon_q6_K_row)(const uint8_t *row, const hik_block_q8_K *a, int32_t blocks, int T, float *output,
                                  int32_t output_stride) {
    float sums[4] = {0, 0, 0, 0};
    for (int32_t b = 0; b < blocks; b++) {
        const uint8_t *p = row + b * 210;
        const float d = hik_half_to_float(hik_load_u16(p + 208));
        int32x4_t isum[4] = {vdupq_n_s32(0), vdupq_n_s32(0), vdupq_n_s32(0), vdupq_n_s32(0)};
        for (int half = 0; half < 2; half++) {
            const uint8_t *ql = p + half * 64;
            const uint8_t *qh = p + 128 + half * 32;
            const int8_t *scales = (const int8_t *)(p + 192 + half * 8);
            for (int i = 0; i < 2; i++) {
                // 16 要素ずつ: 要素 i × 16 + j の下位 4 ビットは ql[j] か ql[j + 32] の上下，上位 2 ビットは qh[j] の 2 ビットずつ
                const uint8x16_t first = vld1q_u8(ql + i * 16), second = vld1q_u8(ql + 32 + i * 16), high = vld1q_u8(qh + i * 16);
                int8x16_t q[4];
                q[0] = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(first, vdupq_n_u8(0x0F)), vshlq_n_u8(vandq_u8(high, vdupq_n_u8(3)), 4))), vdupq_n_s8(32));
                q[1] = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(second, vdupq_n_u8(0x0F)), vshlq_n_u8(vandq_u8(vshrq_n_u8(high, 2), vdupq_n_u8(3)), 4))), vdupq_n_s8(32));
                q[2] = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(first, 4), vshlq_n_u8(vandq_u8(vshrq_n_u8(high, 4), vdupq_n_u8(3)), 4))), vdupq_n_s8(32));
                q[3] = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(second, 4), vshlq_n_u8(vshrq_n_u8(high, 6), 4))), vdupq_n_s8(32));
                for (int part = 0; part < 4; part++) {
                    // 32 個の組 part の前半(i = 0)か後半(i = 1)の 16 個．尺度は 16 個ごと
                    const int32_t scale = scales[part * 2 + i];
                    const int offset = half * 128 + part * 32 + i * 16;
                    for (int t = 0; t < T; t++) {
                        isum[t] = vmlaq_n_s32(isum[t], HIK_NEON_DOT16(q[part], vld1q_s8(a[(size_t)t * blocks + b].qs + offset)), scale);
                    }
                }
            }
        }
        for (int t = 0; t < T; t++) sums[t] = fmaf((float)vaddvq_s32(isum[t]), d * a[(size_t)t * blocks + b].d, sums[t]);
    }
    for (int t = 0; t < T; t++) output[(size_t)t * output_stride] = sums[t];
}

/// トークンを 4 つずつに分け，それぞれで重みのすべての行を回す
HIK_NEON_ATTR static int32_t HIK_NEON_NAME(hik_mul_mat_neon)(int32_t type, const uint8_t *weights, size_t row_bytes, int32_t rows,
                                                          int32_t columns, const void *activations, int32_t tokens, float *output,
                                                          int32_t output_stride) {
    const int is_k = type == HIK_TYPE_Q4_K || type == HIK_TYPE_Q6_K;
    if (!is_k && hik_block32_bytes_neon(type) == 0) return -1;
    const int32_t blocks = columns / (is_k ? 256 : 32);
    for (int32_t t0 = 0; t0 < tokens; t0 += 4) {
        const int32_t count = tokens - t0 < 4 ? tokens - t0 : 4;
        for (int32_t r = 0; r < rows; r++) {
            const uint8_t *row = weights + (size_t)r * row_bytes;
            float *out = output + (size_t)t0 * output_stride + r;
#define HIK_NEON_CALL(T)                                                                                                          \
    do {                                                                                                                           \
        if (type == HIK_TYPE_Q4_K) {                                                                                               \
            HIK_NEON_NAME(hik_neon_q4_K_row)(row, (const hik_block_q8_K *)activations + (size_t)t0 * blocks, blocks, T, out,        \
                                             output_stride);                                                                       \
        } else if (type == HIK_TYPE_Q6_K) {                                                                                        \
            HIK_NEON_NAME(hik_neon_q6_K_row)(row, (const hik_block_q8_K *)activations + (size_t)t0 * blocks, blocks, T, out,        \
                                             output_stride);                                                                       \
        } else {                                                                                                                   \
            HIK_NEON_NAME(hik_neon_block32_row)(type, row, (const hik_block_q8_0 *)activations + (size_t)t0 * blocks, blocks, T,   \
                                                out, output_stride);                                                               \
        }                                                                                                                          \
    } while (0)
            switch (count) {
            case 4: HIK_NEON_CALL(4); break;
            case 3: HIK_NEON_CALL(3); break;
            case 2: HIK_NEON_CALL(2); break;
            default: HIK_NEON_CALL(1); break;
            }
#undef HIK_NEON_CALL
        }
    }
    return 0;
}
