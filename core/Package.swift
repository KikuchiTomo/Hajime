// swift-tools-version: 6.1
import PackageDescription

// 層と依存の向きは docs/dev/ARCHITECTURE.md．ここを変えたら
// .claude/skills/hajime-architecture/scripts/check_layers.py の ALLOWED も合わせる．
let package = Package(
    name: "HajimeCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HajimeDomain", targets: ["HajimeDomain"]),
        .library(name: "HajimeApplication", targets: ["HajimeApplication"]),
        .library(name: "HajimeEngine", targets: ["HajimeEngine"]),
        .library(name: "HajimeConverter", targets: ["HajimeConverter"]),
        .library(name: "HajimeInference", targets: ["HajimeInference"]),
        .library(name: "HajimePersistence", targets: ["HajimePersistence"]),
    ],
    traits: [
        .trait(name: "Zenzai", description: "Zenzai でかな漢字変換する．llama.cpp が要る"),
        // 切ると azooKey の fork を組み込まず，自作のかな漢字変換のエンジン(HajimeConverter)だけで組む(--disable-default-traits)
        .trait(name: "AzooKey", description: "azooKey の fork のかな漢字変換を使う"),
        .default(enabledTraits: ["Zenzai", "AzooKey"]),
    ],
    dependencies: [
        // fork を revision で固定する(docs/dev/UPSTREAM.md)．
        .package(
            url: "https://github.com/KikuchiTomo/AzooKeyKanaKanjiConverter",
            revision: "959ebd1baa1b6801b65b036074d3567e5353456c",
            traits: [.trait(name: "Zenzai", condition: .when(traits: ["Zenzai"]))]
        ),
    ],
    targets: [
        .target(name: "HajimeDomain"),
        .target(name: "HajimeApplication", dependencies: ["HajimeDomain"]),
        // 自作のかな漢字変換のエンジン(azooKey の変換器の代わり．辞書を読むだけの写しで，格子と最短経路を求める)
        .target(name: "HajimeConverter", dependencies: ["HajimeDomain"]),
        // 自作の推論エンジン(llama.cpp の代わり．GGUF を読み，llama の形のモデルを CPU で動かす)．C の計算の芯だけに頼る
        .target(name: "HajimeInference", dependencies: ["CInferenceKernels"]),
        // 自作の推論エンジンの計算の芯(C)．汎用の道と AVX2 の道を持ち，実行時に cpuid で選ぶ(配布物 1 つで AVX2 の無い CPU も同じ結果)
        .target(name: "CInferenceKernels"),
        .target(
            name: "HajimeEngine",
            dependencies: [
                "HajimeDomain",
                "HajimeApplication",
                "HajimeConverter",
                "HajimeInference",
                .product(name: "KanaKanjiConverterModuleWithDefaultDictionary", package: "AzooKeyKanaKanjiConverter", condition: .when(traits: ["AzooKey"])),
                .target(name: "CWindowsHash", condition: .when(platforms: [.windows])),
                .target(name: "CWindowsProcess", condition: .when(platforms: [.windows])),
            ],
            // Zenzai は llama.cpp(C++)を使うので，エンジンを読み込むターゲットは C++ との相互運用を有効にする
            swiftSettings: [.interoperabilityMode(.Cxx, .when(traits: ["Zenzai"]))]
        ),
        // Windows の CNG(BCrypt)で SHA-256 を求め，ファイルの属性を読む C のラッパー(同梱の辞書とモデルの確認と，その記録．ADR 0017)．Windows のほかでは何もしない
        .target(name: "CWindowsHash", linkerSettings: [.linkedLibrary("bcrypt", .when(platforms: [.windows])), .linkedLibrary("advapi32", .when(platforms: [.windows]))]),
        // 開いているファイルを引き継がせずに子プロセスを起動する C のラッパー．Windows のほかでは何もしない
        .target(name: "CWindowsProcess"),
        // Windows のスペルチェッカー(ISpellChecker)を呼ぶ C のラッパー．Windows のほかでは何もしない
        .target(name: "CWindowsSpellCheck", linkerSettings: [.linkedLibrary("ole32", .when(platforms: [.windows]))]),
        // コマンド(hajime-ime)が使う Windows の API(入力モードの切り替え・コンソールへの出力・サンドボックスの見分け)を呼ぶ C のラッパー．Windows のほかでは何もしない
        .target(name: "CWindowsControl", linkerSettings: [
            .linkedLibrary("user32", .when(platforms: [.windows])), .linkedLibrary("imm32", .when(platforms: [.windows])),
            .linkedLibrary("advapi32", .when(platforms: [.windows])),
        ]),
        .target(name: "HajimePersistence", dependencies: [
            "HajimeDomain", "HajimeApplication",
            .target(name: "CWindowsSpellCheck", condition: .when(platforms: [.windows])),
            .target(name: "CWindowsHash", condition: .when(platforms: [.windows])),
            .target(name: "CWindowsControl", condition: .when(platforms: [.windows])),
        ]),
        .target(name: "HajimeIPC", dependencies: [
            "HajimeDomain", "HajimeApplication",
            .target(name: "CWindowsControl", condition: .when(platforms: [.windows])),
        ]),
        .executableTarget(
            name: "hajime-engine-host",
            dependencies: ["HajimeDomain", "HajimeApplication", "HajimeEngine", "HajimePersistence", "HajimeIPC"],
            swiftSettings: [.interoperabilityMode(.Cxx, .when(traits: ["Zenzai"]))],
            // Windows ではウィンドウを持たないプログラムにする．コンソールのプログラムだと，インストーラーやサインインのときの起動で
            // 黒いコンソールのウィンドウが出る(main.swift を使うので入り口は C ランタイムの mainCRTStartup のまま)
            linkerSettings: [.unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"], .when(platforms: [.windows]))]
        ),
        // ほかの道具から Hajime IME を操作するコマンド(R-40)
        .executableTarget(name: "hajime-ime", dependencies: ["HajimeDomain", "HajimeApplication", "HajimePersistence", "HajimeIPC"]),
        // 入れずに変換を試す道具(make try)
        .executableTarget(
            name: "hajime-playground",
            dependencies: ["HajimeDomain", "HajimeApplication", "HajimeEngine", "HajimePersistence", "HajimeConverter", "HajimeInference"],
            swiftSettings: [.interoperabilityMode(.Cxx, .when(traits: ["Zenzai"]))]
        ),
        .target(name: "HajimeTestSupport", dependencies: ["HajimeDomain", "HajimeApplication"], path: "Tests/Support"),
        .testTarget(name: "HajimeDomainTests", dependencies: ["HajimeDomain"]),
        .testTarget(name: "HajimeConverterTests", dependencies: ["HajimeDomain", "HajimeConverter"]),
        .testTarget(name: "HajimeInferenceTests", dependencies: ["HajimeInference", "CInferenceKernels"]),
        .testTarget(name: "HajimeIPCTests", dependencies: ["HajimeDomain", "HajimeApplication", "HajimeIPC", "HajimeTestSupport"]),
        .testTarget(name: "HajimeApplicationTests", dependencies: ["HajimeDomain", "HajimeApplication", "HajimeTestSupport"]),
        // Fixtures は #filePath から読む(古いバージョンの設定のファイル)．リソースとして入れない
        .testTarget(name: "HajimePersistenceTests", dependencies: ["HajimeDomain", "HajimePersistence"], exclude: ["Fixtures"]),
        .testTarget(
            name: "HajimeEngineTests",
            // 品詞の ID を本体の辞書の語と比べるため，エンジンのモジュールも直接使う
            dependencies: ["HajimeDomain", "HajimeApplication", "HajimeEngine", "HajimePersistence", "HajimeTestSupport",
                           .product(name: "KanaKanjiConverterModuleWithDefaultDictionary", package: "AzooKeyKanaKanjiConverter", condition: .when(traits: ["AzooKey"]))],
            swiftSettings: [.interoperabilityMode(.Cxx, .when(traits: ["Zenzai"]))]
        ),
    ],
    swiftLanguageModes: [.v6]
)
