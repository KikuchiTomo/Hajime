// 自作の推論エンジン(HajimeInference)の計算の芯(行列とベクトルの積・活性の量子化・SiLU と指数関数)．
//
// 同じ計算を 2 つの道で持つ．どちらも結果はビット単位で同じ(整数の和は正確で，単精度の計算の順と FMA の使い方を同じにする):
// - 汎用の道: どの CPU でも動く C(FMA は libm の fmaf．FMA の命令の無い CPU でも正しく丸める)
// - AVX2 の道: x86 で AVX2・FMA・F16C を OS が使える CPU だけ．関数ごとに target 属性で組み立て，実行時に cpuid で選ぶ
// Swift は実行時に命令を選べないので，選ぶのはこの C の側で行う．配布物 1 つで，AVX2 の無い CPU でも同じ結果を出す．
// 計算の手順は ggml(llama.cpp の CPU の計算．MIT)の考え方に合わせ，ggml_v_expf は書き写した
#ifndef HAJIME_INFERENCE_KERNELS_H
#define HAJIME_INFERENCE_KERNELS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// AVX2 の道を使えるか(x86 で AVX2・FMA・F16C があり，OS が YMM のレジスタを保存する)．x86 のほかでは 0
int32_t hik_has_avx2(void);

/// arm64 で 8 ビットの内積の命令(sdot．ARMv8.2 の DotProd)を使えるか．arm64 のほかでは 0
int32_t hik_has_dotprod(void);

/// 行列とベクトルの積の道
enum {
    HIK_PATH_PORTABLE = 0,
    HIK_PATH_AVX2 = 1,
    /// arm64 の NEON(sdot を使わない)
    HIK_PATH_NEON = 2,
    /// arm64 の NEON と sdot
    HIK_PATH_NEON_DOTPROD = 3,
};

/// 活性を q8_0(q8_1)にした 32 個のブロック．d と s は半精度に丸めた値を単精度で持つ(s は q8_1 だけ)
typedef struct {
    float d;
    float s;
    int8_t qs[32];
} hik_block_q8_0;

/// 活性を q8_K にした 256 個のブロック．sums は 32 個ごと，sums16 は 16 個ごとの整数の和
typedef struct {
    float d;
    int32_t sums[8];
    int16_t sums16[16];
    int8_t qs[256];
} hik_block_q8_K;

/// 活性の型
enum {
    HIK_ACTIVATION_Q8_0 = 0,
    HIK_ACTIVATION_Q8_1 = 1,
    HIK_ACTIVATION_Q8_K = 2,
};

/// x(k 個．k はブロックの長さの倍数)を量子化して y に書く(どちらの道でも同じ計算なので，道は選ばない)
void hik_quantize(int32_t activation_type, const float *x, void *y, int32_t k);

/// output[t × output_stride + r] = 重みの行 r · 活性の行 t(t < tokens，r < rows)．
/// weight_type は GGML の型の番号(q4_0 2，q5_0 6，q5_1 7，q8_0 8，q4_K 12，q6_K 14，iq4_nl 20)．
/// 活性は tokens 行で，行ごとに columns / ブロックの長さ 個のブロックが続く．path は HIK_PATH_*(その CPU で使える道)．
/// どの道でも結果はビット単位で同じ．使えない型なら -1 を返す
int32_t hik_mul_mat(int32_t weight_type, const uint8_t *weights, size_t row_bytes, int32_t rows, int32_t columns,
                    const void *activations, int32_t tokens, float *output, int32_t output_stride, int32_t path);

/// 8 行ずつ並べ替えた重みの大きさ(バイト)．並べ替えない型なら 0(q4_K・q6_K だけ)
size_t hik_repacked_bytes(int32_t weight_type, int32_t rows, int32_t columns);

/// 重みを 8 行ずつ並べ替えて output(hik_repacked_bytes の大きさ)に書く．使えない型なら -1
int32_t hik_repack(int32_t weight_type, const uint8_t *weights, size_t row_bytes, int32_t rows, int32_t columns, void *output);

/// 並べ替えた重みで hik_mul_mat と同じ計算をする(AVX2 の道．結果はビット単位で同じ)．AVX2 の無い CPU では呼ばない
int32_t hik_mul_mat_repacked(int32_t weight_type, const void *packed, int32_t rows, int32_t columns, const void *activations,
                             int32_t tokens, float *output, int32_t output_stride);

/// 1 つのトークンの注意(64 個より少ないトークンの道．Swift の AttentionScratch.attendRows と同じ計算)．
/// query は頭 × head_dim の単精度，keys・values は半精度のキャッシュ(場所ごとに row_stride 個)．
/// 見る場所は先頭から prefix 個と extra(extra_count 個)．output に頭 × head_dim を書く．head_dim は 16 の倍数
void hik_attend(const float *query, const uint16_t *keys, const uint16_t *values, int32_t row_stride, int32_t head_count,
                int32_t key_value_head_count, int32_t head_dim, float scale, int32_t prefix, const int32_t *extra,
                int32_t extra_count, float *output, int32_t avx2);

/// y[i] = x[i] を半精度にしたビット(最も近い値へ，中間は偶数へ．Swift の HalfPrecision.half と同じ．NaN は扱わない)
void hik_to_halves(const float *x, uint16_t *y, int32_t n, int32_t avx2);

/// gate[i] = silu(gate[i]) × up[i](silu は ggml_v_silu の近似．8 個に満たない端は libm の expf)
void hik_silu_mul(float *gate, const float *up, int32_t n, int32_t avx2);

/// y[i] = exp(x[i])(ggml_v_expf の近似．n は 8 の倍数)
void hik_exp(const float *x, float *y, int32_t n, int32_t avx2);

#ifdef __cplusplus
}
#endif

#endif
