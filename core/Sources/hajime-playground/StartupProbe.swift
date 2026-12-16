import Foundation
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 起動から最初の変換ができるまでの時間を，アプリの組み立て(macOS の CompositionRoot・hajime-engine-host)と同じ順で測る．
/// Zenzai モデルと同梱の辞書(渡せば言語モデルの表と，探索の表の組も)を確かめ，エンジンを作り，warmUp してから最初の変換をする．
/// アプリを入れずに，確かめる処理を変えたときの前後を比べるため(CPU 時間は /usr/bin/time などで外から測る)．
/// recordPath を渡すと，アプリと同じく確かめた結果をそのファイルに記録し，次からは変わっていないファイルのハッシュを求めない(ADR 0017)
@MainActor
enum StartupProbe {
    static func run(zenzaiPath: String?, fastZenzaiPath: String?, jinenPath: String? = nil, fastJinenPath: String? = nil, dictionaryPath: String,
                    languageModelPath: String? = nil, searchTablesPath: String? = nil, recordPath: String? = nil) throws {
        let clock = ContinuousClock()
        let start = clock.now
        let resources = StartupResources.verified(
            zenzai: zenzaiPath.map { URL(fileURLWithPath: $0) },
            fastZenzai: fastZenzaiPath.map { URL(fileURLWithPath: $0) },
            jinen: jinenPath.map { URL(fileURLWithPath: $0) },
            fastJinen: fastJinenPath.map { URL(fileURLWithPath: $0) },
            dictionary: URL(fileURLWithPath: dictionaryPath, isDirectory: true),
            languageModel: languageModelPath.map { URL(fileURLWithPath: $0) },
            searchTables: searchTablesPath.map { URL(fileURLWithPath: $0, isDirectory: true) },
            records: recordPath.map { FileVerificationRecordStore(fileURL: URL(fileURLWithPath: $0)) },
            appVersion: recordPath == nil ? "" : "hajime-playground")
        let verified = clock.now
        guard let dictionary = try? resources.dictionary?.get() else {
            print("同梱の辞書を確かめられませんでした")
            exit(1)
        }
        // 表を渡したのに使えなければ，表なしの時間を表ありと取り違えないよう止める
        let tables = try resources.searchTables?.get()
        guard searchTablesPath == nil || tables != nil else {
            print("探索の表がありません")
            exit(1)
        }
        let memory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-startup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: memory) }
        let engine = try AzooKeyConverterEngine(memoryDirectory: memory, versionString: "hajime-playground", zenzai: try? resources.zenzai?.get(),
                                                fastZenzai: try? resources.fastZenzai?.get(), jinen: try? resources.jinen?.get(),
                                                fastJinen: try? resources.fastJinen?.get(), dictionaryDirectory: dictionary.url,
                                                languageModel: tables?.languageModel ?? (try? resources.languageModel?.get()), searchModel: tables?.model)
        let created = clock.now
        engine.warmUp()
        let warmed = clock.now
        let session = engine.makeSession()
        _ = session.candidates(for: "とうきょうとちじにきく")
        session.endComposition()
        let converted = clock.now
        print("確認 \(verified - start)  エンジン \(created - verified)  warmUp \(warmed - created)  最初の変換 \(converted - warmed)  合計 \(converted - start)")
    }
}
