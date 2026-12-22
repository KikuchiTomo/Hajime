#!/bin/sh
# 公開済みの古い版と今の版を，同じ同期のフォルダーに交互に当てて，書き直しが収まることと，設定の値が失われないことを確かめる(R-15)．
# 古い版は，タグの本物のコードを別のプロセスとしてビルドする．
# 使い方: tools/sync/check_old_version.sh [古い版のタグ(既定 v0.4.4)] [新しい版(既定は作業中のコード)]
set -eu
root=$(git rev-parse --show-toplevel)
old=${1:-v0.4.4}
new=${2:-}
work="$root/build/sync-versions"

prepare() { # <名前> <版(空なら作業中のコード)>
    package="$work/$1"
    mkdir -p "$package"
    rm -rf "${package:?}/Sources"
    mkdir -p "$package/Sources/sync-device"
    if [ -n "$2" ]; then
        git -C "$root" archive "$2" core/Sources/HajimeDomain core/Sources/HajimeApplication core/Sources/HajimePersistence | tar -x -C "$package"
        mv "$package"/core/Sources/* "$package/Sources/"
        rm -rf "${package:?}/core"
    else
        cp -R "$root/core/Sources/HajimeDomain" "$root/core/Sources/HajimeApplication" "$root/core/Sources/HajimePersistence" "$package/Sources/"
    fi
    cp "$root/tools/sync/device/main.swift" "$package/Sources/sync-device/main.swift"
    cat > "$package/Package.swift" <<'PACKAGE'
// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "SyncDevice",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "HajimeDomain"),
        .target(name: "HajimeApplication", dependencies: ["HajimeDomain"]),
        .target(name: "HajimePersistence", dependencies: ["HajimeDomain", "HajimeApplication"]),
        .executableTarget(name: "sync-device", dependencies: ["HajimeDomain", "HajimeApplication", "HajimePersistence"]),
    ],
    swiftLanguageModes: [.v6]
)
PACKAGE
    swift build --package-path "$package" --product sync-device
}

prepare old "$old"
prepare new "$new"
exec python3 -I "$root/tools/sync/check_versions.py" "$work/old/.build/debug/sync-device" "$work/new/.build/debug/sync-device" "$root"
