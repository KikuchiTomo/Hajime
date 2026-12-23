import Foundation

/// 初期設定ウィザードのデータ(章・ページ・場面・文・設定の割り当て)．
/// design/onboarding/pages.json から作った OnboardingGuideSource を読む．Windows と Linux も同じ JSON を読む(settings::onboarding)．
/// 書き方は tools/onboarding/generate.py を参照．場面をコマの並びにするのは OnboardingPlayer
public struct OnboardingGuide: Sendable, Equatable, Decodable {
    /// ボタンや見出しの文．名前は JSON の ui と同じ
    public let ui: [String: String]
    /// 最初のページに並べる，基本の設定の項目
    public let overview: [Overview]
    /// キーの名前．OS ごとの名前が無ければ common，それも無ければそのまま出す
    public let keys: [String: [String: String]]
    public let panel: PanelTexts
    /// 設定の画面のページの識別子(SettingsView.Page の case の名前)と，画面に出す名前．ページを分け直したときは，pages.json の places だけを直す
    public let places: [String: String]
    public let chapters: [Chapter]
    public let settings: [String: Setting]
    public private(set) var pages: [Page]

    /// 見本に入れる文．候補のウィンドウの文(文字種・意味・連想)は本物の候補と同じ名前を使うので，読むのは製品に部品の無い絵の中の名前だけ
    public struct PanelTexts: Sendable, Equatable, Decodable {
        public let labels: [String: String]
    }

    public struct Overview: Sendable, Equatable, Decodable {
        public let page: String
        public let label: String
        public let note: String
    }

    public struct Chapter: Sendable, Equatable, Decodable, Identifiable {
        public let id: String
        public let name: String
        /// 舞台の背景の色(DesignTokens.OnboardingStage の名前)
        public let color: String
    }

    /// 設定の 1 項目．値の範囲と名前は設定の画面と同じ
    public struct Setting: Sendable, Equatable, Decodable {
        public enum Kind: String, Sendable, Decodable {
            case toggle, pick, num
            /// 設定の画面の一覧で編集する
            case list
            /// 値を見せるだけ
            case note
        }

        public struct Option: Sendable, Equatable, Decodable {
            public let value: String
            public let label: Label
            public let note: String?
        }

        public let kind: Kind
        public let label: String
        public let options: [Option]?
        public let min: Double?
        public let max: Double?
        public let step: Double?
        /// 値の 100 倍を出す(0.8 は「80 %」)
        public let percent: Bool?
        public let unit: String?
        /// 0 のときに数の代わりに出す文
        public let zero: String?
        /// 一覧を編集する設定の画面のページ(places の名前)
        public let place: String?

        private enum CodingKeys: String, CodingKey {
            case kind, label, options, min, max, step, percent, unit, zero
            case place = "where"
        }
    }

    /// OS で違うことのある文
    public enum Label: Sendable, Equatable, Decodable {
        case same(String)
        case byPlatform(mac: String, win: String)

        private struct Pair: Decodable {
            let mac: String
            let win: String
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .same(text)
            } else {
                let pair = try container.decode(Pair.self)
                self = .byPlatform(mac: pair.mac, win: pair.win)
            }
        }

        public var macOS: String {
            switch self {
            case .same(let text), .byPlatform(mac: let text, win: _): text
            }
        }
    }

    public struct Page: Sendable, Equatable, Decodable, Identifiable {
        public enum Kind: String, Sendable, Decodable {
            case welcome
            /// 基本の設定の終わり
            case ready
            /// 機能の紹介の章の一覧
            case contents
            /// 機能の紹介の終わり
            case end
        }

        /// 入力欄の見せ方
        public enum Look: String, Sendable, Decodable {
            case doc, chat, app, term
        }

        public struct Operation: Sendable, Equatable, Decodable {
            public let key: String
            public let text: String
        }

        /// 試し入力の例と，試すこと
        public struct TryInput: Sendable, Equatable, Decodable {
            public let input: String
            public let text: String
        }

        /// 表に並べる候補
        public struct Grid: Sendable, Equatable, Decodable {
            public let entries: [String]
            public let total: Int

            private enum CodingKeys: String, CodingKey {
                case entries = "a"
                case total
            }
        }

        /// 設定の値で変わる文字やウィンドウ．value があればいつもそれを使う
        public struct Variable: Sendable, Equatable, Decodable {
            public let of: String?
            public let map: [String: JSONValue]?
            public let value: JSONValue?
            /// 単語や変換マクロの書式(「日報 {date}」)を，今の値にしたもの
            public let template: String?
        }

        public struct Scene: Sendable, Equatable, Decodable {
            public let when: [String: JSONValue]?
            public let steps: [[String: JSONValue]]
            /// 変換した所から始まる場面で，そこまでに打ったキー(「syasinwotoru Space」)．画面には出さず，本物のエンジンと比べるテストだけが使う
            public let from: String?
        }

        public let id: String
        public let chapter: String
        public let title: String
        /// 何のページか．画面には出さず，読み上げに使う
        public let body: String
        /// 画面に出す文．通信のように，選ぶ前に知らせる必要があることだけ
        public let notice: String?
        public let kind: Kind?
        public let look: Look?
        /// 入力欄の上に出す，相手の発言
        public let bubble: String?
        public let app: String?
        public let set: [String]?
        /// set の選択肢をカードで並べる
        public let cards: Bool?
        public let more: [String]?
        /// 編集する設定の画面のページ(places の名前)
        public let link: String?
        /// 既定がオフの機能で，設定に触れるまで仮に見せる値
        public let show: [String: JSONValue]?
        /// 補足の文(all・mac・win・linux)
        public let os: [String: String]?
        /// macOS だけに出す，コピーできるコマンド
        public let macCommand: String?
        public let ops: [Operation]?
        public fileprivate(set) var see: [String]?
        /// 機能が働く OS(mac・win・linux)．書いていなければ，どの OS にも出す
        public let only: [String]?
        public let `try`: TryInput?
        /// 一覧で書いた候補をツリー表示に置きかえない
        public let keepList: Bool?
        public let grid: Grid?
        public let vars: [String: Variable]?
        public let scenes: [Scene]
    }

    /// 埋め込んだデータを読む．形が合わなければ投げる(テストで確かめているので，配布物では起きない)
    public static func load() throws -> OnboardingGuide {
        try JSONDecoder().decode(OnboardingGuide.self, from: Data(OnboardingGuideSource.json.utf8))
    }

    /// os(mac・win・linux)で働く機能のページだけにする
    public func limited(to os: String) -> OnboardingGuide {
        var guide = self
        guide.pages.removeAll { $0.only?.contains(os) == false }
        let shown = Set(guide.pages.map(\.id))
        for index in guide.pages.indices { guide.pages[index].see?.removeAll { !shown.contains($0) } }
        return guide
    }

    /// index のページを，舞台の窓にどう組み立てるか．設定が 1 つだけで，下のボタンで選べるページは，実演を窓いっぱいに見せる．
    /// 白い面に並べるページは，右と左を交互にする(apps/windows の scene::page_layout と同じ決まり)
    public func stageLayout(of index: Int) -> StageLayout {
        let page = pages[index], names = page.set ?? []
        let isShort = names.count <= 1 && (page.more ?? []).isEmpty && page.kind == nil && page.notice == nil
        let fits = names.first.flatMap { settings[$0] }.map { setting in
            switch setting.kind {
            case .num: false
            case .pick: (setting.options ?? []).count <= 3
            default: true
            }
        } ?? true
        return isShort && fits ? .open : index.isMultiple(of: 2) ? .right : .left
    }

    /// index のページを見せる場面
    public func stageScene(of index: Int) -> StageScene {
        StageScene(page: pages[index].id, chapter: chapterIndex(ofPage: index), index: index, layout: stageLayout(of: index))
    }

    /// 機能の紹介の章の一覧のページ
    public var contentsPage: Int? { pages.firstIndex { $0.kind == .contents } }

    /// chapter のページの番号の範囲(ページは章の順に並ぶ)
    public func pages(in chapter: Chapter) -> Range<Int> {
        let start = pages.firstIndex { $0.chapter == chapter.id } ?? 0
        return start..<(start + pages.count { $0.chapter == chapter.id })
    }

    /// キーキャップに出すキーの名前(macOS)．single なら入力モードを 1 つのキーで切り替える
    public func macKeyLabel(_ key: String, single: Bool) -> String {
        (single ? keys["macSingle"]?[key] : nil) ?? keys["mac"]?[key] ?? keys["common"]?[key] ?? key
    }
}
