import Foundation

/// この Mac の設定と同期のファイルを突き合わせ，両方を同じ中身にする(R-15)．
///
/// - まとまり(SyncGroup)ごとに，最後に変えた時刻が新しい方を採る．時刻が同じなら，中身が違っても取り込まず，書き直しもしない．
///   同じ時刻の違いは，書いた側のバージョンが読めない値を落としただけのもので，互いに書き直すと終わらなくなる
/// - 範囲が「この Mac だけ」のまとまりは，この Mac の値を変えず，同期のファイルにある値(ほかの Mac のもの)も消さない
/// - バージョンの違う Mac とも同期する．取り込むまとまりに無い項目(古いバージョンの知らない項目)はこの Mac の値を残し，
///   同期のファイルにあるこのバージョンの読めない項目と値(新しいバージョンのもの)は，書き出すときに残す
/// - 0.4.4 までは読めない値を残さずに書き直すので，ファイルを分ける．新しいバージョンどうしは document で，0.4.4 までとは legacy で受け渡す(LegacySync)
/// - ユーザー辞書は語の和集合にする．消した語は削除の記録(消した時刻)で伝え，削除の記録より後に登録し直した語は残す
/// - 削除の記録は `tombstoneLifetime` を過ぎたら捨てる(ファイルが大きくなり続けないように)
public enum SyncMerge {
    public static let tombstoneLifetime: TimeInterval = 180 * 24 * 60 * 60

    public struct Result: Sendable, Equatable {
        /// 突き合わせたあとのこの Mac の設定(JSON のオブジェクト)
        public var settings: [String: JSONValue]
        public var ledger: SyncLedger
        /// 同期のファイルに書く中身
        public var document: SyncDocument
        /// 0.4.4 までのバージョンが読み書きする同期のファイルに書く中身
        public var legacyDocument: SyncDocument
        /// この Mac の設定が変わったか(取り込んだか)
        public var changedLocal: Bool
        /// 同期のファイルを書き直す必要があるか
        public var changedRemote: Bool
        public var changedLegacy: Bool
    }

    /// localFields はまとまりを同期していても，この Mac の値を変えず，同期のファイルの値(ほかの Mac のもの)も変えない項目
    public static func merge(local: [String: JSONValue], ledger: SyncLedger, remote: SyncDocument?, legacy: SyncDocument? = nil,
                             scopes: [SyncGroup: SyncScope], localFields: Set<String> = [], now: Date) -> Result {
        var result = Result(settings: local, ledger: ledger, document: remote ?? SyncDocument(), legacyDocument: legacy ?? SyncDocument(),
                            changedLocal: false, changedRemote: false, changedLegacy: false)
        for group in SyncGroup.syncableCases where group != .dictionary && (scopes[group] ?? group.defaultScope) == .synced {
            importGroup(group, into: &result, localFields: localFields)
            exportGroup(group, from: &result, localFields: localFields)
        }
        if (scopes[.dictionary] ?? SyncGroup.dictionary.defaultScope) == .synced {
            mergeDictionary(&result, now: now)
        }
        result.ledger.lastSyncedAt = now
        result.changedLocal = result.settings != local
        result.changedRemote = remote.map { $0 != result.document } ?? true
        result.changedLegacy = legacy.map { $0 != result.legacyDocument } ?? true
        return result
    }

    /// 新しい方のまとまりを取り込む
    private static func importGroup(_ group: SyncGroup, into result: inout Result, localFields: Set<String>) {
        let original = result.ledger.groupModifiedAt[group] ?? .distantPast
        var time = original
        let names = group.fieldNames.filter { !localFields.contains($0) }
        if let payload = result.document.groups[group] {
            if payload.modifiedAt > time {
                for name in names {
                    if let value = payload.values[name] {
                        result.settings[name] = value
                    } else if Settings.fieldNamesOmittedWhenNil.contains(name) {
                        result.settings[name] = nil
                    }
                    // そのほかの項目が無いのは，書いた Mac のバージョンが古くてその項目を知らないとき．この Mac の値を残す
                }
                time = payload.modifiedAt
            } else if let known = result.ledger.knownFields[group] {
                // バージョンを上げて知った項目は，時刻が同じでも取り込む．前のバージョンでは読めずに既定値のままだったため
                for name in names where !known.contains(name) && result.settings[name] == LegacySync.currentDefaults[name] {
                    if let value = payload.values[name] { result.settings[name] = value }
                }
            } else {
                // 0.4.4 から上げて初めての同期．この Mac の値は 0.4.4 の読めた値なので，0.4.4 が書いた値と同じに扱う
                adoptFirstTime(payload.values, names: names, isNewer: time > payload.modifiedAt, into: &result.settings)
            }
        }
        if let payload = result.legacyDocument.groups[group] {
            let last = result.ledger.legacy[group]
            if payload.modifiedAt > time {
                LegacySync.adopt(payload.values, since: last ?? .defaults, names: names, into: &result.settings)
                // さらに古いバージョンのキーの項目は，設定を作るときに新しい項目へ移し替える
                for name in group.legacyFieldNames where !localFields.contains(name) { result.settings[name] = payload.values[name] }
                time = payload.modifiedAt
                // この PC でも変えていて，まだ渡していない項目があれば，合わせた値を新しい時刻で両方に渡す
                if LegacySync.updated(payload.values, with: result.settings, since: last ?? .defaults, names: names) != payload.values {
                    time = time.addingTimeInterval(1)
                }
            } else if payload.modifiedAt < time {
                // この PC の方が新しくても，前のやり取りのあとに 0.4.4 の側で変えた項目があれば取り込む．一覧は両方の変更を合わせ，
                // ほかの両方で変えた項目は，新しいこの PC の値のままにする
                let last = last ?? .defaults
                let accepted = names.filter { name in
                    if case .array? = result.settings[name] { return true }
                    return result.settings[name] == last.own[name]
                }
                LegacySync.adopt(payload.values, since: last, names: accepted, into: &result.settings)
            }
            if payload.modifiedAt == time {
                recordExchange(of: group, file: payload.values, in: &result, localFields: localFields)
            }
        }
        result.ledger.knownFields[group] = group.fieldNames.sorted()
        if time > original { result.ledger.groupModifiedAt[group] = time }
    }

    /// isNewer は，同期したあとに 0.4.4 でまとまりを変えていたか．変えていれば，変えたところだけを remote に当てる
    private static func adoptFirstTime(_ remote: [String: JSONValue], names: [String], isNewer: Bool, into settings: inout [String: JSONValue]) {
        for name in names {
            guard let value = remote[name], let own = settings[name] else { continue }
            if LegacySync.readable(name, value) == nil || !LegacySync.knows(name) {
                // 0.4.4 では選べなかった値と項目．既定値のままなら，同期のファイルの値にする
                if own == LegacySync.currentDefaults[name] { settings[name] = value }
            } else {
                let isDefault = isNewer && value == LegacySync.currentDefaults[name]
                settings[name] = SyncThreeWay.merge(ours: value, base: isDefault ? LegacyDefaults.values[name] : LegacySync.readable(name, value), edited: own)
            }
        }
    }

    /// この Mac の方が新しいまとまりを，それぞれの同期のファイルに書き出す
    private static func exportGroup(_ group: SyncGroup, from result: inout Result, localFields: Set<String>) {
        let time = result.ledger.groupModifiedAt[group] ?? .distantPast
        let own = values(of: group, in: result.settings)
        let payload = result.document.groups[group]
        if payload.map({ $0.modifiedAt < time }) ?? true {
            var written = own
            if let payload {
                let read = reread(payload.values)
                for (name, value) in payload.values {
                    if localFields.contains(name) || (!Settings.fieldNames.contains(name) && !group.legacyFieldNames.contains(name)) {
                        // この Mac だけの項目と，このバージョンの知らない項目は，同期のファイルにある値(ほかの Mac のもの)を残す
                        written[name] = value
                    } else if let own = own[name], let read = read[name], read != value {
                        // このバージョンが読み切れない値は，変えたところだけを当てて残す
                        written[name] = SyncThreeWay.merge(ours: value, base: read, edited: own)
                    }
                }
            }
            for name in localFields where group.fieldNames.contains(name) { written[name] = payload?.values[name] }
            result.document.groups[group] = .init(modifiedAt: time, values: written)
        }
        let legacy = result.legacyDocument.groups[group]
        if legacy.map({ $0.modifiedAt < time }) ?? true {
            let written = LegacySync.updated(
                legacy?.values ?? values(of: group, in: LegacyDefaults.values), with: own, since: result.ledger.legacy[group] ?? .defaults,
                names: group.fieldNames.filter { !localFields.contains($0) }
            )
            result.legacyDocument.groups[group] = .init(modifiedAt: time, values: written)
            recordExchange(of: group, file: written, in: &result, localFields: localFields)
        }
    }

    /// 0.4.4 のファイルとこの PC の値を，同じ時刻の組として残す．この Mac だけの項目はやり取りしていないので，前の組のままにする
    private static func recordExchange(of group: SyncGroup, file: [String: JSONValue], in result: inout Result, localFields: Set<String>) {
        let last = result.ledger.legacy[group] ?? .defaults
        var own = values(of: group, in: result.settings)
        for name in localFields where group.fieldNames.contains(name) { own[name] = last.own[name] }
        result.ledger.legacy[group] = .init(file: file, own: own)
    }

    /// 同期のファイルの値を，このバージョンが読んで書き戻した形．もとの値と違うところが，このバージョンの読み切れない値
    private static func reread(_ values: [String: JSONValue]) -> [String: JSONValue] {
        (try? SettingsCoding.object(of: SettingsCoding.settings(from: LegacySync.currentDefaults.merging(values) { $1 }))) ?? values
    }

    /// 語の和集合をとり，削除の記録より後に登録した語だけを残す
    private static func mergeDictionary(_ result: inout Result, now: Date) {
        let documents = [result.document, result.legacyDocument]
        var tombstones = result.ledger.dictionaryTombstones
        for (key, time) in documents.flatMap(\.tombstones) { tombstones[key] = max(tombstones[key] ?? .distantPast, time) }
        tombstones = tombstones.filter { now.timeIntervalSince($0.value) < tombstoneLifetime }

        var order: [String] = []
        var entries: [String: SyncDocument.DictionaryEntry] = [:]
        func add(_ entry: SyncDocument.DictionaryEntry) {
            let key = Self.key(reading: entry.reading, word: entry.word)
            if let existing = entries[key] {
                // 品詞とコメントは，あとで登録し直した(品詞やコメントを変えた)方を採る
                if entry.addedAt > existing.addedAt { entries[key] = entry }
            } else {
                order.append(key)
                entries[key] = entry
            }
        }
        for entry in localDictionary(result.settings) {
            add(.init(reading: entry.reading, word: entry.word, wordClass: entry.wordClass, comment: entry.comment,
                      addedAt: result.ledger.dictionaryAddedAt[key(reading: entry.reading, word: entry.word)] ?? .distantPast))
        }
        documents.flatMap(\.dictionary).forEach(add)
        let kept = order.compactMap { key -> SyncDocument.DictionaryEntry? in
            guard let entry = entries[key] else { return nil }
            if let removed = tombstones[key], removed >= entry.addedAt { return nil }
            return entry
        }
        result.settings["userDictionary"] = .array(kept.map { entry in
            var fields: [String: JSONValue] = ["reading": .string(entry.reading), "word": .string(entry.word)]
            fields["wordClass"] = entry.wordClass.map(JSONValue.string)
            fields["comment"] = entry.comment.flatMap { $0.isEmpty ? nil : JSONValue.string($0) }
            return .object(fields)
        })
        result.ledger.dictionaryAddedAt = times(kept)
        result.ledger.dictionaryTombstones = tombstones
        write(kept, tombstones: tombstones, to: &result.document)
        write(kept, tombstones: tombstones, to: &result.legacyDocument)
    }

    /// 語と登録の時刻が同じなら書き直さない．並びは PC ごとに違うので比べない(互いに自分の並びで書き直し続けないように)
    private static func write(_ entries: [SyncDocument.DictionaryEntry], tombstones: [String: Date], to document: inout SyncDocument) {
        document.tombstones = tombstones
        guard times(entries) != times(document.dictionary) else { return }
        // 登録の時刻が同じ語は，ファイルにある形のまま残す(このバージョンの知らない品詞を書き換えないため)
        let written = Dictionary(document.dictionary.map { (key(reading: $0.reading, word: $0.word), $0) }, uniquingKeysWith: { first, _ in first })
        document.dictionary = entries.map { entry in
            guard let existing = written[key(reading: entry.reading, word: entry.word)], existing.addedAt == entry.addedAt else { return entry }
            return existing
        }
    }

    private static func times(_ entries: [SyncDocument.DictionaryEntry]) -> [String: Date] {
        Dictionary(entries.map { (key(reading: $0.reading, word: $0.word), $0.addedAt) }, uniquingKeysWith: max)
    }

    /// まとまりに入る項目の値
    public static func values(of group: SyncGroup, in object: [String: JSONValue]) -> [String: JSONValue] {
        Dictionary(uniqueKeysWithValues: group.fieldNames.compactMap { name in object[name].map { (name, $0) } })
    }

    /// ユーザー辞書の語を引く鍵
    public static func key(reading: String, word: String) -> String { "\(reading)\t\(word)" }

    private static func localDictionary(_ object: [String: JSONValue]) -> [(reading: String, word: String, wordClass: String?, comment: String?)] {
        guard case .array(let items)? = object["userDictionary"] else { return [] }
        return items.compactMap { item in
            guard case .object(let fields) = item, case .string(let reading)? = fields["reading"], case .string(let word)? = fields["word"] else { return nil }
            func text(_ name: String) -> String? {
                guard case .string(let value)? = fields[name] else { return nil }
                return value
            }
            return (reading, word, text("wordClass"), text("comment"))
        }
    }

    /// この Mac で設定を変えたときに記録をつける．まとまりの値が変わったら時刻を記し，辞書の語の登録と削除を記す
    /// localFields(この Mac だけの項目)だけが変わったときは，まとまりを変えたことにしない(ほかの Mac に送らない)
    public static func noteChange(from old: [String: JSONValue], to new: [String: JSONValue], ledger: inout SyncLedger,
                                  localFields: Set<String> = [], now: Date) {
        for group in SyncGroup.syncableCases {
            let before = values(of: group, in: old).filter { !localFields.contains($0.key) }
            let after = values(of: group, in: new).filter { !localFields.contains($0.key) }
            guard before != after else { continue }
            // 取り込んだまとまりより必ず新しくする．時計が遅れていたり，取り込みと同じ秒に変えたりしても，変えたことが届くように
            ledger.groupModifiedAt[group] = max(now, (ledger.groupModifiedAt[group] ?? .distantPast).addingTimeInterval(1))
        }
        // 品詞の無い語(古いバージョンが書いた語)は，読むときと同じ品詞とみなして比べる．
        // 新しいバージョンで保存し直しただけで，すべての語を登録し直したことにしないため
        func classes(_ object: [String: JSONValue]) -> [String: String] {
            Dictionary(localDictionary(object).map {
                (key(reading: $0.reading, word: $0.word), ($0.wordClass ?? DefaultSettings.legacyUserWordClass.rawValue) + "\t" + ($0.comment ?? ""))
            }, uniquingKeysWith: { first, _ in first })
        }
        let classesBefore = classes(old)
        let classesAfter = classes(new)
        let before = Set(classesBefore.keys)
        let after = Set(classesAfter.keys)
        // 品詞やコメントを変えた語は登録し直したものとして時刻を記す(ほかの Mac の古い値で戻さないように)
        let reclassified = after.intersection(before).filter { classesBefore[$0] != classesAfter[$0] }
        for added in after.subtracting(before).union(reclassified) { noteAdded(added, at: now, in: &ledger) }
        for removed in before.subtracting(after) { noteRemoved(removed, at: now, in: &ledger) }
    }

    /// previous から noted までに付いた記録(突き合わせた結果を書いているあいだに noteChange が付けたもの)を，
    /// 突き合わせたあとの記録 ledger に移す．突き合わせで取り込んだ記録より必ず新しくする
    public static func keepChanges(from previous: SyncLedger, to noted: SyncLedger, in ledger: inout SyncLedger) {
        for (group, time) in noted.groupModifiedAt where previous.groupModifiedAt[group] != time {
            ledger.groupModifiedAt[group] = max(time, (ledger.groupModifiedAt[group] ?? .distantPast).addingTimeInterval(1))
        }
        for (key, time) in noted.dictionaryAddedAt where previous.dictionaryAddedAt[key] != time { noteAdded(key, at: time, in: &ledger) }
        for (key, time) in noted.dictionaryTombstones where previous.dictionaryTombstones[key] != time { noteRemoved(key, at: time, in: &ledger) }
    }

    private static func noteAdded(_ key: String, at time: Date, in ledger: inout SyncLedger) {
        ledger.dictionaryAddedAt[key] = newer(time, than: key, in: ledger)
        ledger.dictionaryTombstones[key] = nil
    }

    private static func noteRemoved(_ key: String, at time: Date, in ledger: inout SyncLedger) {
        ledger.dictionaryTombstones[key] = newer(time, than: key, in: ledger)
        ledger.dictionaryAddedAt[key] = nil
    }

    /// まとまりと同じく，語の今ある記録(取り込んだ登録や削除)より必ず新しい時刻にする．時計が遅れた機械で消した語が，次の同期で戻らないように
    private static func newer(_ time: Date, than key: String, in ledger: SyncLedger) -> Date {
        let known = [ledger.dictionaryAddedAt[key], ledger.dictionaryTombstones[key]].compactMap { $0 }.max()
        return max(time, (known ?? .distantPast).addingTimeInterval(1))
    }
}
