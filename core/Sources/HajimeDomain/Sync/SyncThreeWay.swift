/// 相手が変えたところだけを，この PC の値に移す(R-15)．
///
/// バージョンの違う Hajime IME は，知らない項目や値を落として書き戻す．書き戻された値をそのまま使うと，相手が触っていない値まで失う．
/// 相手が変える前の値(base)と変えたあとの値(edited)を比べ，違うところだけを ours に当てる
enum SyncThreeWay {
    static func merge(ours: JSONValue, base: JSONValue?, edited: JSONValue) -> JSONValue {
        if edited == base || edited == ours { return ours }
        switch (ours, edited) {
        case (.object(let ours), .object(let edited)):
            guard case .object(let base)? = base else { return .object(ours.merging(edited) { _, new in new }) }
            return .object(merge(ours: ours, base: base, edited: edited))
        case (.array(let ours), .array(let edited)):
            guard case .array(let base)? = base else { return .array(edited) }
            return .array(merge(ours: ours, base: base, edited: edited))
        default:
            return edited
        }
    }

    /// base にあって edited に無い項目は，相手が消したもの．ours だけにある項目は，相手が知らないものなので残す
    static func merge(ours: [String: JSONValue], base: [String: JSONValue], edited: [String: JSONValue]) -> [String: JSONValue] {
        var result = ours
        for (name, value) in edited where value != base[name] {
            result[name] = ours[name].map { merge(ours: $0, base: base[name], edited: value) } ?? value
        }
        for name in base.keys where edited[name] == nil { result[name] = nil }
        return result
    }

    /// 一覧は要素ごとに比べる．id のある要素は id で，無い要素は中身で同じものとみなす
    private static func merge(ours: [JSONValue], base: [JSONValue], edited: [JSONValue]) -> [JSONValue] {
        let baseElements = Dictionary(base.map { (identity($0), $0) }, uniquingKeysWith: { first, _ in first })
        let editedElements = Dictionary(edited.map { (identity($0), $0) }, uniquingKeysWith: { first, _ in first })
        var present = Set<JSONValue>()
        var result: [JSONValue] = []
        for element in ours {
            let key = identity(element)
            present.insert(key)
            if let value = editedElements[key] {
                result.append(merge(ours: element, base: baseElements[key], edited: value))
            } else if baseElements[key] == nil {
                result.append(element)
            }
        }
        for element in edited where baseElements[identity(element)] == nil && present.insert(identity(element)).inserted { result.append(element) }
        return reordered(result, base: base.map(identity), edited: edited.map(identity))
    }

    /// 相手が並べ替えていれば，両方にある要素を相手の並びにする．この PC だけの要素の位置は変えない
    private static func reordered(_ elements: [JSONValue], base: [JSONValue], edited: [JSONValue]) -> [JSONValue] {
        let kept = Set(base).intersection(edited)
        guard base.filter(kept.contains) != edited.filter(kept.contains) else { return elements }
        let rank = Dictionary(edited.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var sorted = elements.filter { rank[identity($0)] != nil }.sorted { rank[identity($0)]! < rank[identity($1)]! }[...]
        return elements.map { rank[identity($0)] == nil ? $0 : sorted.removeFirst() }
    }

    private static func identity(_ element: JSONValue) -> JSONValue {
        if case .object(let fields) = element, let id = fields["id"] { return id }
        return element
    }
}
