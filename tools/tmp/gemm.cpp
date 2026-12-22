// 一時(マージしない): simd_gemm を，端の列が残る大きさで，定義どおりの 3 重の繰り返しと比べる
#include "simd-gemm.h"
#include <cstdio>
#include <vector>
int main() {
    int bad = 0;
    for (int N : {64, 60, 68, 72, 67}) for (int M : {1, 7, 64}) {
        const int K = 64; std::vector<float> A(M*K), B(K*N), C(M*N, 0.f);
        // 小さい整数なので，足す順が違っても丸めの差は出ない．違えば計算の誤り
        for (int i = 0; i < M*K; i++) A[i] = (float) (i*7 % 23 - 11);
        for (int i = 0; i < K*N; i++) B[i] = (float) (i*5 % 19 - 9);
        simd_gemm(C.data(), A.data(), B.data(), M, K, N);
        int wrong = 0;
        for (int i = 0; i < M; i++) for (int j = 0; j < N; j++) { float s = 0; for (int k = 0; k < K; k++) s += A[i*K+k]*B[k*N+j]; wrong += s != C[i*N+j]; }
        printf("%s N=%d M=%d 違う要素 %d\n", LABEL, N, M, wrong); bad += wrong;
    }
    return bad != 0;
}
