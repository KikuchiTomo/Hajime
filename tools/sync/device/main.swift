// 同期の試験の 1 台分(tools/sync/check_old_version.sh)．0.4.4 のコードと今のコードの両方でビルドするので，両方にある API だけを使う．
// 使い方: sync-device <端末のフォルダ> <同期のフォルダ> <今の時刻(秒)> <操作の JSON の配列>
import Foundation
import HajimeApplication
import HajimeDomain
import HajimePersistence

let arguments = CommandLine.arguments
let device = URL(fileURLWithPath: arguments[1], isDirectory: true)
let folder = URL(fileURLWithPath: arguments[2], isDirectory: true)
let now = Date(timeIntervalSince1970: Double(arguments[3])!)
let operations = try JSONDecoder().decode([[String: JSONValue]].self, from: Data(arguments[4].utf8))

let settings = FileSettingsStore(fileURL: device.appendingPathComponent("settings.json"))
let synchronizer = SettingsSynchronizer(settings: settings, stateStore: FileSyncStateStore(fileURL: device.appendingPathComponent("sync-state.json")),
                                        clock: { now })
let runner = FolderSyncRunner(synchronizer: synchronizer, settings: settings,
                              dictionaries: ImportedDictionaryStore(directory: device.appendingPathComponent("dictionaries", isDirectory: true)))
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]

func overlay(_ values: [String: JSONValue], on settings: Settings) throws -> Settings {
    try SettingsCoding.settings(from: SettingsCoding.object(of: settings).merging(values) { $1 })
}

func emit(_ value: JSONValue) throws {
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

for operation in operations {
    guard case .string(let name)? = operation["op"] else { fatalError("op が無い") }
    switch name {
    case "scopes":
        for group in SyncGroup.syncableCases { try synchronizer.setScope(.synced, for: group) }
    case "sync":
        if let problem = await runner.syncSettings(in: folder) { fatalError("同期できない: \(problem)") }
    case "set":
        guard case .object(let values)? = operation["values"] else { fatalError("values が無い") }
        let next = try overlay(values, on: settings.current)
        try settings.update { $0 = next }
    case "dump":
        try emit(.object(try SettingsCoding.object(of: settings.current)))
    case "groups":
        try emit(.object(Dictionary(uniqueKeysWithValues: SyncGroup.syncableCases.map { ($0.rawValue, .array($0.fieldNames.map(JSONValue.string))) })))
    case "accepts":
        // 値の候補のうち，そのまま読めるもの
        guard case .string(let field)? = operation["field"], case .array(let candidates)? = operation["values"] else { fatalError("field か values が無い") }
        try emit(.array(try candidates.filter { candidate in
            try SettingsCoding.object(of: SettingsCoding.settings(from: [field: candidate]))[field] == candidate
        }))
    default: fatalError("知らない操作: \(name)")
    }
}
