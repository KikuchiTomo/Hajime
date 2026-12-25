#!/bin/sh
# 標準入力のリリースのタグ(1 行に 1 つ)を古い順に並べて出す．形の違う行(vX.Y.Z・vX.Y.Z-rcN でないもの)は出さない．
# 正式版は同じ X.Y.Z のリリース候補より新しい: v0.4.22 < v0.5.0-rc1 < v0.5.0-rc2 < v0.5.0-rc10 < v0.5.0．
# GNU の sort -V は v0.5.0-rc1 を v0.5.0 より後ろに並べるので，(X, Y, Z, 正式版なら 1・候補なら 0, 候補の番号)の数の列にして並べる
# 使い方: git ls-remote --tags --refs origin 'refs/tags/v*' | sed 's|.*refs/tags/||' | tools/release/sort_tags.sh
set -eu
grep -Ex 'v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?' \
  | awk '{
      split(substr($0, 2), parts, /[.-]/)
      final = (parts[4] == "") ? 1 : 0
      candidate = final ? 0 : substr(parts[4], 3)
      printf "%d %d %d %d %d %s\n", parts[1], parts[2], parts[3], final, candidate, $0
    }' \
  | sort -n -k1,1 -k2,2 -k3,3 -k4,4 -k5,5 \
  | cut -d ' ' -f 6
