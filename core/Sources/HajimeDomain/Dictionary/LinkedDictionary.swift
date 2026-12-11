import Foundation

/// リンクした辞書 1 つ．利用者が管理する辞書のファイル(ユーザー辞書のインポートと同じ形式)を指し，
/// Hajime IME はファイルを読むだけで書き換えない．ファイルが更新されたら読み直す．
/// パスは端末ごとに違うので，同期する設定(Settings)には入れず，端末ごとのファイルに保存する
public struct LinkedDictionary: Sendable, Equatable, Codable, Hashable, Identifiable {
    public var id: String
    /// ファイルの絶対パス．利用者がファイルの選択画面で選んだもの
    public var path: String
    public var isEnabled: Bool

    public init(id: String, path: String, isEnabled: Bool = true) {
        self.id = id
        self.path = path
        self.isEnabled = isEnabled
    }

    /// リンクできる長さのパスか(DefaultSettings.maximumLinkedDictionaryPathBytes まで)
    public static func isLinkable(path: String) -> Bool {
        !path.isEmpty && path.utf8.count <= DefaultSettings.maximumLinkedDictionaryPathBytes
    }

    /// 保存したファイルから読んだ一覧を使える形にする．id が空のもの，パスが空か長すぎるもの，id かパスが重なるものを除き，上限の数までにする
    public static func sanitized(_ list: [LinkedDictionary]) -> [LinkedDictionary] {
        var ids = Set<String>()
        var paths = Set<String>()
        let valid = list.filter { !$0.id.isEmpty && isLinkable(path: $0.path) && ids.insert($0.id).inserted && paths.insert($0.path).inserted }
        return Array(valid.prefix(DefaultSettings.maximumLinkedDictionaries))
    }
}

extension LinkedDictionary: CustomStringConvertible, CustomDebugStringConvertible {
    // パスにはユーザー名やプロジェクト名が入るので，ログには出さない
    public var description: String { "LinkedDictionary(id: \(id), isEnabled: \(isEnabled))" }
    public var debugDescription: String { description }
}

/// リンクした辞書のファイルを読めなかった理由
public enum LinkedDictionaryFailure: String, Sendable, Equatable, CaseIterable, Error {
    /// ローカルの絶対パスでない
    case invalidPath
    /// ファイルが無い
    case missing
    /// 開けない，またはテキストとして読めない
    case unreadable
    /// サイズが上限(DefaultSettings.maximumLinkedDictionaryFileBytes)を超えている
    case tooLarge
    /// 単語の数が上限(DefaultSettings.maximumLinkedDictionaryEntries)を超えている
    case tooManyEntries

    /// 失敗したあとも，前回読めた内容を使い続けるか．
    /// ファイルはあるのに読めないときは，書きかけや一時的な破損のことがあるので前回の内容を残す．
    /// ファイルが無いときは，利用者が削除したものとして空にする
    public var keepsPreviousEntries: Bool {
        switch self {
        case .unreadable, .tooLarge, .tooManyEntries: true
        case .invalidPath, .missing: false
        }
    }
}

/// リンクした辞書を最後に読んだ時刻と結果．起動のたびに読み直すので保存しない
public struct LinkedDictionaryStatus: Sendable, Equatable {
    /// 最後に読もうとした時刻．まだ読んでいなければ nil
    public var lastReadAt: Date?
    /// 最後に読もうとしたときの失敗．読めていれば nil
    public var failure: LinkedDictionaryFailure?
    /// 今使っている単語の数．失敗して前回の内容を残しているときは，その数
    public var entryCount: Int
    /// 形式の誤りで読み飛ばした行の数
    public var skippedLineCount: Int

    public init(lastReadAt: Date? = nil, failure: LinkedDictionaryFailure? = nil, entryCount: Int = 0, skippedLineCount: Int = 0) {
        self.lastReadAt = lastReadAt
        self.failure = failure
        self.entryCount = entryCount
        self.skippedLineCount = skippedLineCount
    }
}

/// ファイルが更新されたかを見分ける値．更新時刻とサイズのどちらかが変われば，更新されたとみなす
public struct LinkedDictionaryFileStamp: Sendable, Equatable {
    public var modifiedAt: Date
    public var size: Int

    public init(modifiedAt: Date, size: Int) {
        self.modifiedAt = modifiedAt
        self.size = size
    }
}

/// リンクした辞書の単語を，ユーザー辞書の単語と合わせる規則
public enum LinkedDictionaryMerging {
    /// ユーザー辞書の単語のあとに，リンクした辞書の単語を並べる．
    /// 読みと単語が同じものはユーザー辞書の方(品詞とコメント)を使い，リンクした辞書どうしでは先にある方を使う
    public static func merged(user: [UserDictionaryEntry], linked: [UserDictionaryEntry]) -> [UserDictionaryEntry] {
        guard !linked.isEmpty else { return user }
        var seen = Set(user.map { Key($0) })
        return user + linked.filter { seen.insert(Key($0)).inserted }
    }

    private struct Key: Hashable {
        let reading: String
        let word: String
        init(_ entry: UserDictionaryEntry) {
            reading = entry.reading
            word = entry.word
        }
    }
}
