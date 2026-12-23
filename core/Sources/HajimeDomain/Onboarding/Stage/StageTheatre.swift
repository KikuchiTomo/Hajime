/// 窓に載せるページの種類
public enum StageScene: Sendable, Equatable {
    case hero, setupSwitch, style, live, view, theme, updates, done
    /// 機能の紹介(章とページの番号と，組み立て)
    case tour(chapter: Int, page: Int, layout: StageLayout)

    public init(page id: String, chapter: Int, index: Int, layout: StageLayout) {
        switch id {
        case "welcome": self = .hero
        case "switch": self = .setupSwitch
        case "style": self = .style
        case "live": self = .live
        case "view": self = .view
        case "theme": self = .theme
        case "updates": self = .updates
        case "ready": self = .done
        default: self = .tour(chapter: chapter, page: index, layout: layout)
        }
    }

    public var layout: StageLayout? {
        if case .tour(_, _, let layout) = self { layout } else { nil }
    }

    /// 日の高さ(光の面の色の置き方)．同じ章でも，ページごとに変える
    fileprivate var day: Double {
        switch self {
        case .hero: 0.3
        case .setupSwitch: 0.38
        case .style: 0.5
        case .live: 0.26
        case .view: 0.62
        case .theme: 0.44
        case .updates: 0.16
        case .done: 0.9
        case .tour(_, let page, _): [0.3, 0.52, 0.2, 0.66, 0.4, 0.12, 0.58, 0.34][page % 8]
        }
    }

    /// 白い面の中心と半分の大きさ．無いページでは nil
    fileprivate func card(isJapanese: Bool) -> (Double, Double, Double, Double)? {
        switch self {
        case .setupSwitch: (isJapanese ? 822 : 378, 369, 216, 189)
        case .done: (788, 388, 250, 288)
        case .tour(_, _, .right): (814, 388, 224, 288)
        case .tour(_, _, .left): (386, 388, 224, 288)
        default: nil
        }
    }
}

/// 機能の紹介のページの組み立て
public enum StageLayout: Sendable, Equatable {
    /// 実演を窓いっぱいに見せ，設定は下のボタンで選ぶ
    case open
    /// 実演の右か左に，設定を並べる白い面を置く
    case right, left
}

/// ページが今の設定から受け取る値と文
public struct StageFacts: Sendable, Equatable {
    public var style = 0
    public var isLive = true
    public var view = 0
    public var theme = 0
    public var checksUpdates = false
    /// 英数とかなにするキーの名前
    public var switchNames = ["英数", "かな"]
    /// 今のページの題(行ごと)
    public var title: [String] = []
    public var notice: String?
    /// 完了のページに並べる，項目の名前と選んだ値
    public var summary: [[String]] = []
    public var themeNames: [String] = []
    public var look: StageLook?
    /// 一覧の上の文字種と，足元の案内(キーと名前)
    public var variants: [String] = []
    public var hoveredTheme: Int?

    public init() {}
}

public enum StagePhase: Sendable, Equatable {
    case intro, open, ending, closed
}

/// 初期設定の舞台: 光の面でできた液体の窓と，始まり・ページの移り変わり・終わりの動き．
/// 動きの式と数は，利用者と決めた見本(2026-12-23)と同じにしてある．
/// 座標は，窓が (150, 88) から 900 × 600 に来る 1200 × 760 の舞台で数える．画面がこれより広ければ，まわりも暗い舞台にする．
/// 1 つのスレッドだけで使う(macOS では，入力を遅らせないよう，描画用のスレッドに置く)
public final class StageTheatre {
    public static let size = (width: 1200.0, height: 760.0)
    public static let window = StageRect(150, 88, 900, 600)
    static let center = StagePoint(600, 388)
    public static let backdrop = StageColor(0.0235, 0.0275, 0.102)
    static let paper = StageColor(0.996, 0.992, 0.982)
    static let white = StageColor(1, 0.992, 0.976)
    static let inkColor = StageColor(0x17151F)
    static let quietInk = StageColor(0x6A6558)

    private static func palette(_ colors: Int...) -> StagePalette { colors.map { StageColor($0) } }

    /// テーマごとの光の面の色(テーマの選択肢の順)
    static let themes: [StagePalette] = [
        palette(0x2B1FC4, 0x7A63FF, 0xFF6B7E, 0xFFC7A0), palette(0x1E33D6, 0x5F86FF, 0xA6D0FF, 0xF0DBFF), palette(0x141A4A, 0x3E49B0, 0x98A2FF, 0xFF9E85),
        palette(0x5B6B86, 0x93A3B8, 0xCDD3DB, 0xF2E6D8), palette(0x2A0A5E, 0x7A2A9E, 0xFF3F9B, 0xFFC766), palette(0xA8323C, 0xE8705A, 0xF6B07C, 0xFCE6BC),
        palette(0x45109A, 0xC527B0, 0xFF5A9D, 0x74E8EE), palette(0x0A5A45, 0x2FA06C, 0xA9DD86, 0xF8EA94), palette(0x2F5880, 0x78A9C8, 0xCFE0E0, 0xFAD5B8),
        palette(0x101014, 0x4A4A55, 0x00A5B8, 0xFFE600),
    ]
    /// 章ごとの光の面の色(機能の紹介)
    static let chapters: [StagePalette] = [
        themes[0], palette(0x0F2F9E, 0x2F7BFF, 0x6FD0F5, 0xD9F4E6), palette(0x4A1D9E, 0x9A5BEE, 0xF58BC2, 0xFFDDB8), palette(0x06505A, 0x159C94, 0x8FDDB0, 0xF6EFAE),
        palette(0xB2331B, 0xF2753A, 0xFFB55E, 0xFFE7B0), palette(0x7E1140, 0xE0426A, 0xFF9486, 0xFFDDB4), palette(0x0C1B4D, 0x2C4FA8, 0x7C9BE8, 0xF2C7D8),
        palette(0x0C5136, 0x3C9A5E, 0xB3DB82, 0xFAEFA6), palette(0x2A2393, 0x6A6BF0, 0xB9A6FF, 0xFFD2CC), palette(0x82205E, 0xE2568F, 0xFFA17E, 0xFFE3A6),
        palette(0x14324F, 0x3B78A2, 0x9FCFD2, 0xF7E0BE),
    ]
    private static let still = palette(0x3C3C49, 0x63636F, 0x8B8B97, 0xB4B4BE)

    /// ライブ変換のページで打つ文．かなのままの並びと，変換した並び・その意味の色・日の高さ
    private struct Sentence {
        var world: StagePalette
        var day, flash, zoom: Double
        var plain, live: [String]
    }

    private static let sentences = [
        Sentence(world: palette(0x173A9E, 0x4A7FE0, 0x8FB9EC, 0xC9DDF2), day: 0.42, flash: 0, zoom: 0,
                 plain: ["あ", "あs", "あさ", "あさh", "あさは", "あさはあ", "あさはあm", "あさはあめ"],
                 live: ["あ", "あs", "あさ", "あさh", "朝は", "朝はあ", "朝はあm", "朝はあめ", "朝は雨"]),
        Sentence(world: palette(0xE8472B, 0xFF8A3A, 0xFFBE55, 0xFFE9AE), day: 0.8, flash: 0.9, zoom: 0.55,
                 plain: ["ひ", "ひr", "ひる", "ひるh", "ひるは", "ひるはh", "ひるはは", "ひるははr", "ひるははれ"],
                 live: ["ひ", "ひr", "ひる", "ひるh", "昼は", "昼はh", "昼はは", "昼ははr", "昼ははれ", "昼は晴れ"]),
        Sentence(world: palette(0x080C38, 0x242A85, 0x5B4FC0, 0xB7A2F0), day: 0.2, flash: 0, zoom: -0.3,
                 plain: ["よ", "よr", "よる", "よるh", "よるは", "よるはh", "よるはほ", "よるはほs", "よるはほし"],
                 live: ["よ", "よr", "よる", "よるh", "夜は", "夜はh", "夜はほ", "夜はほs", "夜はほし", "夜は星"]),
    ]

    /// 入力方式のページで打つキー(番号)と，出る文字
    static let typing: [[(key: Int, text: String)]] = [
        [(4, "t"), (8, "と"), (17, "とk"), (7, "とき")], [(11, "と"), (14, "とき")], [(4, "t"), (7, "ti"), (26, "tim"), (2, "time")],
        [(4, "t"), (7, "ti"), (26, "tim"), (2, "time")], [(16, "と"), (17, "とき")],
    ]

    /// 時が来たら起こすこと
    private enum Cue {
        case caretOn, caretSweep, caretOff, swell, arrive, slow, quick, scatter, gather(Int, StagePoint), form, land, enter
        case say(String, StageWord.Place), pop(Double, Double), flip, press(Int, String), release, retype
        case utter(String, Bool), become(Int), calm, hush, tell(Int), candidates, scripts, tour(Int), roll(Int), fresh, arrived, notify
        case melt, swirl, letter, launch
    }

    /// 終わりに飛ぶ「あ」
    private struct Letter {
        var x = StageTheatre.center.x
        var y = StageTheatre.center.y
        var scale = StageSpring(0.6, 150, 13)
        var wide = 1.0
        var tall = 1.0
        var alpha = 0.0
        var flight: Double?
    }

    let faces: StageFaces
    public private(set) var phase = StagePhase.open
    public private(set) var scene = StageScene.hero
    private var nextScene = StageScene.hero
    public private(set) var isCalm: Bool
    private(set) var facts = StageFacts()
    /// 替わり目に隠すページの文(facts は次のページのものになる)
    private(set) var shownFacts = StageFacts()
    private var chance: StageChance
    private var agenda = StageAgenda<Cue>()
    private(set) var now = 0.0
    /// 舞台の中の秒(ゆっくりになる所がある)と，その速さ
    private var time = 0.0
    private var pace = 1.0
    private var paceGoal = 1.0
    private var united = StageSpring(1, 60, 9)
    private var card = [StageSpring(980, 78, 11.5), StageSpring(630, 78, 12), StageSpring(0, 78, 11.5), StageSpring(0, 78, 12)]
    private var lightX = StageSpring(600, 60, 13)
    private var lightWidth = StageSpring(450, 60, 13)
    private var day = StageSpring(0.3, 9, 5.4)
    private var night = StageSpring(0, 90, 19)
    private var shiftX = StageSpring(0, 170, 11)
    private var shiftY = StageSpring(0, 170, 11)
    private var zoom = StageSpring(1, 120, 11)
    private var energy = 0.0
    private var flash = 0.0
    private var sway = 60.0
    private let seed: Double
    private var blobs = [StageBlob](repeating: StageBlob(), count: 10)
    private var ripples: [StageRipple] = []
    private var colors = StageTheatre.themes[0]
    private var flood: (x: Double, y: Double, age: Double, to: StagePalette)?
    private var word = StageWord()
    private var ribbon: StageRibbon?
    private var letter: Letter?
    private var target = StagePoint(1048, 17)
    private var isVisible = true
    private var sky = StagePicture()
    private var halo = StagePicture()
    /// 液体の窓の縁(backdrop で求め，縁の光を描くのに使う)
    private var lines: [[StagePoint]] = []
    /// ページを見せ始めた時と，隠し始めた時
    private(set) var entered = 0.0
    public private(set) var left: Double?
    // ---- ページごとの様子
    private(set) var isJapanese = false
    private(set) var flipped = -Double.infinity
    private(set) var typed = ""
    private(set) var lit: Int?
    private(set) var tree = StageTree()
    private(set) var list = StageList()
    /// 開いているテーマの帯の左の端
    private(set) var slot = 0.0
    /// 新しい版の数字に替え始めた時
    private(set) var renewed: Double?
    private(set) var notified: Double?

    public init(faces: StageFaces, seed: UInt64, isCalm: Bool) {
        self.faces = faces
        self.isCalm = isCalm
        chance = StageChance(seed: seed)
        self.seed = chance.between(0, 40)
    }

    private func after(_ milliseconds: Double, _ cue: Cue) { agenda.add(now + milliseconds, cue) }

    // MARK: - 場面

    /// 動きを減らす設定が変わった
    public func setCalm(_ calm: Bool) {
        guard isCalm != calm else { return }
        isCalm = calm
        if calm { settle(nextScene) }
    }

    /// 始まりの場面から見せる
    public func start(_ now: Double) {
        self.now = now
        guard !isCalm else { return settle(.hero) }
        agenda.clear()
        phase = .intro
        scene = .hero
        nextScene = .hero
        united = StageSpring(0, 60, 9)
        night.set(1)
        day.set(-0.32)
        day.tune(-0.2, 5, 4.4)
        sway = 26
        word.set(faces, "", .hero)
        ribbon = StageRibbon(faces, &chance)
        after(3150, .caretOn)
        after(4000, .caretSweep)
        after(5000, .caretOff)
        after(6000, .swell)
        after(6300, .arrive)
    }

    /// 始まりの場面を飛ばす(押したとき)
    public func hurry(_ now: Double) {
        self.now = now
        if phase == .intro { arrive() }
    }

    /// 動かさずに，scene の落ち着いた形にする
    public func settle(_ scene: StageScene) {
        agenda.clear()
        phase = .open
        self.scene = scene
        nextScene = scene
        shownFacts = facts
        united = StageSpring(1, 60, 9)
        night.set(0)
        day.set(scene.day)
        zoom.set(1)
        shiftX.set(0)
        shiftY.set(0)
        ribbon = nil
        letter = nil
        flood = nil
        ripples = []
        energy = 0
        flash = 0
        left = nil
        entered = -.infinity
        placeCard(atOnce: true)
        colors = colors(of: scene)
        let (text, place) = Self.title(of: scene)
        word.set(faces, text, place)
        typed = Self.typing[min(facts.style, 4)].last?.text ?? ""
        tree = StageTree(still: scene == .view)
        list = StageList(isStill: true)
        slot = slotX
        renewed = facts.checksUpdates ? -.infinity : nil
        notified = nil
        if scene == .live {
            let sentence = Self.sentences[0]
            colors = facts.isLive ? sentence.world : Self.still
            word.set(faces, (facts.isLive ? sentence.live : sentence.plain).last ?? "", .live)
        }
    }

    private static func title(of scene: StageScene) -> (String, StageWord.Place) {
        switch scene {
        case .hero: ("始める", .hero)
        case .done: ("完了", .done)
        default: ("", .done)
        }
    }

    private func colors(of scene: StageScene) -> StagePalette {
        if case .tour(let chapter, _, _) = scene { return Self.chapters[chapter % Self.chapters.count] }
        return Self.themes[min(facts.theme, Self.themes.count - 1)]
    }

    private var slotX: Double { 46 + Double(facts.theme) * 54 }

    /// 白い面を，今のページの形へ動かす
    private func placeCard(atOnce: Bool = false) {
        let goal = scene.card(isJapanese: isJapanese) ?? (card[0].value, card[1].value, 0, 0)
        for (index, value) in [goal.0, goal.1, goal.2, goal.3].enumerated() {
            card[index].goal = value
            if atOnce { card[index].set(value) }
        }
        let light: (Double, Double)
        switch scene {
        case .done, .tour(_, _, .right): light = (344, 230)
        case .tour(_, _, .left): light = (856, 230)
        default: light = (600, 450)
        }
        (lightX.goal, lightWidth.goal) = light
        if atOnce {
            lightX.set(light.0)
            lightWidth.set(light.1)
        }
    }

    private func ripple(_ x: Double, _ y: Double, _ strength: Double) {
        guard !isCalm else { return }
        ripples.append(StageRipple(x: x, y: y, strength: strength))
        if ripples.count > 6 { ripples.removeFirst() }
    }

    private func kick(_ x: Double, _ y: Double) {
        ripple(x, y, 1)
        energy = max(energy, 0.6)
    }

    private func shove(_ x: Double, _ y: Double, _ zoom: Double) {
        guard !isCalm else { return }
        shiftX.speed += x
        shiftY.speed += y
        self.zoom.speed += zoom
    }

    /// 光の面の色を，(x, y) から広げて替える
    private func wash(_ to: StagePalette, _ x: Double, _ y: Double) {
        if let flood { colors = flood.to }
        flood = nil
        guard to != colors else { return }
        if isCalm { colors = to } else { flood = (x, y, 0, to) }
    }

    /// ページを替える．facts は次のページのもの
    public func go(_ scene: StageScene, _ facts: StageFacts, _ now: Double) {
        self.now = now
        self.facts = facts
        nextScene = scene
        guard !isCalm, phase != .intro else {
            settle(scene)
            return
        }
        agenda.clear()
        day.tune(scene.day, 9, 4.6)
        if scene != .live { wash(colors(of: scene), Self.center.x, Self.center.y) }
        if !word.text.isEmpty { word.say(faces, "", word.place, slowly: true) }
        left = now
        notified = nil
        // 白い面は先に動き始める
        let shown = self.scene
        self.scene = scene
        placeCard()
        self.scene = shown
        after(210, .enter)
    }

    private func enter() {
        scene = nextScene
        shownFacts = facts
        phase = .open
        left = nil
        entered = now
        isJapanese = false
        flipped = -.infinity
        typed = ""
        lit = nil
        renewed = nil
        placeCard()
        kick(chance.between(260, 940), chance.between(200, 600))
        shove(chance.around(0, 30), chance.around(0, 20), -0.35)
        let (text, place) = Self.title(of: scene)
        if !text.isEmpty {
            after(180, .say(text, place))
            if scene == .done { after(180, .pop(290, 180)) }
        }
        switch scene {
        case .setupSwitch: after(1300, .flip)
        case .style: typeKeys(900)
        case .live:
            wash(Self.still, 330, 380)
            after(700, .tell(0))
        case .view, .theme: sow()
        case .updates where facts.checksUpdates: renew(750)
        default: break
        }
    }

    private func sow() {
        tree = StageTree()
        list = StageList()
        slot = slotX
        if scene == .view, facts.view > 0 {
            after(900, .roll(1))
            return
        }
        after(330, .candidates)
        after(620, .scripts)
        after(1250, .tour(1))
    }

    private func renew(_ wait: Double) {
        after(wait, .fresh)
        after(wait + 1500, .arrived)
        after(wait + 1750, .notify)
    }

    private func typeKeys(_ wait: Double) {
        var at = wait
        for step in Self.typing[min(facts.style, 4)] {
            at += chance.between(190, 330)
            after(at, .press(step.key, step.text))
            after(at + 160, .release)
        }
        after(at + 2600, .retype)
    }

    /// 設定の値が変わった．今のページの動きを，新しい値で始め直す．point は押した所(舞台の座標)
    public func update(_ facts: StageFacts, _ now: Double, at point: StagePoint? = nil) {
        self.now = now
        let before = self.facts
        self.facts = facts
        if left == nil { shownFacts = facts }
        guard phase == .open, left == nil else { return }
        let at = point ?? Self.center
        guard !isCalm else { return settle(scene) }
        switch scene {
        case .style where before.style != facts.style:
            agenda.clear()
            typed = ""
            lit = nil
            flipped = now
            kick(at.x, at.y)
            typeKeys(900)
        case .live where before.isLive != facts.isLive:
            agenda.clear()
            word.say(faces, "", word.place, slowly: true)
            wash(Self.still, at.x, at.y)
            day.goal = 0.26
            after(600, .tell(0))
        case .view where before.view != facts.view:
            agenda.clear()
            kick(600, 400)
            let held = (tree.width, tree.height)
            sow()
            (tree.width, tree.height) = held
            tree.textShown = 1
        case .theme where before.theme != facts.theme:
            agenda.clear()
            wash(colors(of: scene), at.x, at.y)
            kick(at.x, at.y)
            flipped = now
            sow()
            slot = 46 + Double(before.theme) * 54
        case .updates where before.checksUpdates != facts.checksUpdates:
            agenda.clear()
            renewed = nil
            notified = nil
            kick(at.x, at.y)
            if facts.checksUpdates { renew(420) }
        default:
            if before.theme != facts.theme { colors = colors(of: scene) }
        }
    }

    /// 終わりの場面．窓がしずくになり，「あ」が target(入力メニューの所)へ飛び込む
    public func finish(_ target: StagePoint, _ now: Double) {
        self.now = now
        agenda.clear()
        self.target = target
        guard !isCalm else {
            phase = .closed
            return
        }
        phase = .ending
        left = now
        word.say(faces, "", word.place, slowly: true)
        card[2].goal = 0
        card[3].goal = 0
        lightX.goal = Self.center.x
        lightWidth.goal = 450
        // 息を吸うように少しふくらみ，縁から崩れて，ひとしずくになる
        united.speed = 5
        energy = 0.8
        sway = 60
        day.goal = 0.36
        for index in blobs.indices {
            let angle = chance.between(0, turnAround), distance = chance.between(60, 330)
            var blob = StageBlob()
            blob.x = Self.center.x + cosine(angle) * distance * 1.2
            blob.y = Self.center.y + sine(angle) * distance * 0.75
            blob.radius = chance.between(110, 190)
            blob.targetRadius = chance.between(100, 170)
            blob.drag = 4
            blob.growth = 5
            blobs[index] = blob
        }
        after(330, .melt)
        after(430, .swirl)
        after(1120, .letter)
        after(2050, .launch)
    }

    /// 空がちぎれ，ひと呼吸だけゆっくりになってから，窓に集まる
    private func arrive() {
        agenda.clear()
        day.tune(0.3, 14, 6.4)
        ribbon?.finish()
        sway = 96
        energy = 1.1
        flash = 0.75
        night.goal = 0
        zoom.goal = 1
        shove(chance.around(0, 150), chance.around(0, 150), -2.2)
        ripple(480, 440, 1.6)
        var angle = chance.between(0, turnAround)
        for index in blobs.indices {
            angle += 2.399 + chance.around(0, 0.55)
            let distance = chance.between(60, 330), push = chance.between(200, 1100)
            var blob = StageBlob()
            blob.x = Self.center.x + cosine(angle) * distance * 1.3
            blob.y = Self.center.y + sine(angle) * distance * 0.8
            blob.vx = cosine(angle) * push * 1.25
            blob.vy = sine(angle) * push * 0.8
            blob.radius = chance.between(190, 300)
            blob.targetRadius = chance.between(24, 84)
            blob.pull = chance.between(1, 7)
            blob.drag = chance.between(3.2, 5)
            blob.wander = chance.between(1100, 3000)
            blob.growth = chance.between(4.5, 9)
            blobs[index] = blob
        }
        after(230, .slow)
        after(760, .quick)
        after(800, .scatter)
        after(1030, .form)
        after(1230, .land)
    }

    private func perform(_ cue: Cue) {
        switch cue {
        case .caretOn: ribbon?.showsCaret = true
        case .caretSweep:
            ribbon?.sweep()
            day.goal = 0.02
        case .caretOff:
            ribbon?.showsCaret = false
            day.tune(0.3, 7, 4.2)
        case .swell: zoom.goal = 1.07
        case .arrive: arrive()
        case .slow: paceGoal = 0.17
        case .quick: paceGoal = 1.15
        case .scatter:
            var spots = [(250.0, 190.0), (520, 160), (800, 180), (960, 300), (940, 560), (700, 610), (450, 600), (230, 520), (420, 380), (740, 400)]
            for index in spots.indices.dropFirst().reversed() { spots.swapAt(index, min(Int(chance.unit() * Double(index + 1)), index)) }
            for (index, spot) in spots.enumerated() { after(chance.between(0, 230), .gather(index, StagePoint(spot.0, spot.1))) }
        case .gather(let index, let goal):
            blobs[index].goal = goal
            blobs[index].pull = chance.between(34, 105)
            blobs[index].drag = chance.between(6, 10)
            blobs[index].wander = 700
            blobs[index].targetRadius = chance.between(100, 190)
            blobs[index].growth = chance.between(3, 8)
        case .form: united.tune(1, 92, 9)
        case .land:
            paceGoal = 1
            kick(chance.between(250, 950), chance.between(300, 620))
            shove(0, 0, 0.4)
            word.set(faces, "始める", .hero)
            ribbon = nil
            phase = .open
            entered = now
            shownFacts = facts
        case .enter: enter()
        case .say(let text, let place): word.say(faces, text, place, slowly: true)
        case .pop(let x, let y):
            flash = 0.4
            ripple(x, y, 0.8)
            energy = max(energy, 0.45)
        case .flip:
            flip(!isJapanese)
            after(1900, .flip)
        case .press(let key, let text):
            lit = key
            typed = text
            flash = 0.2
        case .release: lit = nil
        case .retype:
            typed = ""
            typeKeys(300)
        case .tell(let index): tell(index)
        case .utter(let text, let slowly): word.say(faces, text, .live, slowly: slowly)
        case .become(let index):
            let sentence = Self.sentences[index % Self.sentences.count]
            wash(sentence.world, 380, 380)
            day.tune(sentence.day, 7, 4)
            energy = 0.55
            ripple(380, 380, 1)
            flash = max(flash, sentence.flash)
            shove(0, 0, sentence.zoom)
        case .calm: wash(Self.still, 330, 380)
        case .hush: word.say(faces, "", .live, slowly: true)
        case .candidates: tree.growCandidates()
        case .scripts: tree.growScripts()
        case .tour(let index): after(tree.tour(index, isLong: scene == .view, now: now), .tour(index + 1))
        case .roll(let index):
            list.row = [0, 1, 2, 1][index % 4]
            after(list.row == 0 ? 900 : 1300, .roll(index + 1))
        case .fresh: renewed = now
        case .arrived:
            kick(420, 380)
            flash = 0.8
            shove(0, 0, 0.35)
        case .notify: notified = now
        case .melt:
            united.tune(0, 150, 24)
            sway = 80
        case .swirl:
            for index in blobs.indices {
                let turn = chance.between(3.2, 7.5), dx = blobs[index].x - Self.center.x, dy = blobs[index].y - Self.center.y
                (blobs[index].vx, blobs[index].vy) = (-dy * turn, dx * turn)
                blobs[index].goal = Self.center
                blobs[index].pull = chance.between(38, 90)
                blobs[index].drag = chance.between(7, 12)
                blobs[index].targetRadius = chance.between(16, 34)
                blobs[index].growth = chance.between(3, 6.5)
            }
        case .letter:
            sway = 9
            for index in blobs.indices {
                blobs[index].goal = StagePoint(Self.center.x + chance.around(0, 20), Self.center.y + chance.around(0, 20))
                blobs[index].pull = 110
                blobs[index].drag = 11
                blobs[index].wander = 260
                blobs[index].targetRadius = chance.between(52, 84)
                blobs[index].growth = 7
            }
            var letter = Letter()
            letter.scale.goal = 1.75
            self.letter = letter
        case .launch:
            energy = 0.7
            letter?.flight = 0
        }
    }

    /// 入力モードの見本を切り替える
    public func flip(_ japanese: Bool) {
        isJapanese = japanese
        flipped = now
        placeCard()
        card[0].stiffness = 120
        card[0].drag = 13
    }

    /// 打つと，かなが溶けて漢字になり，世界がその意味の色になる．オフなら，かなのまま，灰色のまま
    private func tell(_ index: Int) {
        let sentence = Self.sentences[index % Self.sentences.count], isLive = facts.isLive
        let texts = isLive ? sentence.live : sentence.plain
        func hasKanji(_ text: String) -> Bool { text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }
        var at = 0.0
        for (step, text) in texts.enumerated() {
            let converts = isLive && step + 1 == texts.count
            let pause = step > 1 && (text.hasSuffix("は") || text.hasSuffix("ほ")) ? 90.0 : 0
            at += converts ? 430 : chance.between(75, 170) + pause
            let isBig = converts || isLive && step > 0 && hasKanji(text) && !hasKanji(texts[step - 1])
            after(at, .utter(text, isBig))
            if converts { after(at, .become(index)) }
        }
        at += isLive ? 2600 : 1700
        after(at, .hush)
        if !isLive { after(at, .calm) }
        after(at + 550, .tell(index + 1))
    }

    // MARK: - 時間

    /// now(ミリ秒)まで進める．終わりまで来たら phase が closed になる
    public func step(_ now: Double) {
        var left = max(now - self.now, 0)
        // 長く止まっていたとき(ウィンドウを隠していたなど)は，今から続ける
        if left >= 400 {
            left = 16
            self.now = now - left
        }
        while left > 0 {
            let part = min(left, 20)
            left -= part
            advance(self.now + part, part / 1000)
        }
        self.now = now
    }

    private func advance(_ now: Double, _ real: Double) {
        while let (at, cue) = agenda.due(now) {
            self.now = at
            perform(cue)
        }
        self.now = now
        guard !isCalm else { return }
        pace += (paceGoal - pace) * min(real * (paceGoal < pace ? 26 : 7), 1)
        let seconds = real * pace, part = seconds / 2
        time += seconds
        for _ in 0..<2 {
            for index in card.indices { card[index].step(part) }
            shiftX.step(part)
            shiftY.step(part)
            united.step(part)
            lightX.step(part)
            lightWidth.step(part)
            day.step(part)
            night.step(part)
            zoom.step(part)
            for index in blobs.indices {
                var blob = blobs[index]
                let angle = sine(blob.x * 0.011 + time * 2.3 + seed) * cosine(blob.y * 0.013 - time * 1.7) * turnAround
                blob.vx += ((blob.goal.x - blob.x) * blob.pull - blob.vx * blob.drag + cosine(angle) * blob.wander) * part
                blob.vy += ((blob.goal.y - blob.y) * blob.pull - blob.vy * blob.drag + sine(angle) * blob.wander) * part
                blob.x += blob.vx * part
                blob.y += blob.vy * part
                blob.radius += (blob.targetRadius - blob.radius) * min(part * blob.growth, 1)
                blobs[index] = blob
            }
        }
        energy *= exponential(-seconds * 1.5)
        flash *= exponential(-seconds * 3.6)
        for index in ripples.indices { ripples[index].age += seconds }
        ripples.removeAll { $0.age >= 1.8 }
        if var running = flood {
            running.age += seconds
            flood = running
            if running.age > 1.35 {
                colors = running.to
                flood = nil
            }
        }
        word.step(seconds)
        ribbon?.step(real)
        if scene == .view, facts.view > 0 {
            list.step(real)
            tree.width.goal = StageList.size.width
            tree.height.goal = StageList.size.height
            for _ in 0..<2 {
                tree.width.step(real / 2)
                tree.height.step(real / 2)
            }
            tree.textShown = min(tree.textShown + real * 4, 1)
        } else if scene == .view || scene == .theme {
            tree.step(real, now: now)
        }
        slot += (slotX - slot) * min(real * 9, 1)
        fly(real)
    }

    /// 反対へ引いて，ためて，弧を描いて飛び込む．速さは，遅い → 止まる → 一気，と変える
    private func fly(_ seconds: Double) {
        let back = 0.46, hold = 0.16, length = 0.74
        guard var letter else { return }
        defer { if self.letter != nil { self.letter = letter } }
        letter.alpha = min(letter.alpha + seconds * 5, 1)
        guard var time = letter.flight else {
            letter.scale.step(seconds / 2)
            letter.scale.step(seconds / 2)
            return
        }
        time += seconds
        letter.flight = time
        let isUp = target.y < Self.center.y
        let start = isUp ? StagePoint(556, 446) : StagePoint(548, 338)
        let first = isUp ? StagePoint(520, 690) : StagePoint(500, 120)
        let second = isUp ? StagePoint(target.x + 34, 470) : StagePoint(target.x + 26, 330)
        if time < back {
            let eased = 1 - power(1 - time / back, 3)
            letter.x = Self.center.x + (start.x - Self.center.x) * eased
            letter.y = Self.center.y + (start.y - Self.center.y) * eased
            letter.scale.set(1.75 - 0.42 * eased)
            (letter.wide, letter.tall) = (1 + 0.16 * eased, 1 - 0.14 * eased)
            for index in blobs.indices {
                let angle = Double(index) * 2.4
                blobs[index].goal = StagePoint(letter.x + cosine(angle) * 17, letter.y + sine(angle) * 13)
                blobs[index].pull = 210
                blobs[index].drag = 21
                blobs[index].wander = 120
                blobs[index].targetRadius = 46 - 8 * eased
                blobs[index].growth = 9
            }
            return
        }
        if time < back + hold {
            let t = (time - back) / hold
            (letter.wide, letter.tall) = (1.16 - 0.06 * t, 0.86 - 0.04 * t)
            return
        }
        let t = min((time - back - hold) / length, 1), along = power(t, 2.35), target = target
        func curve(_ u: Double) -> StagePoint {
            let v = 1 - u
            func mix(_ part: KeyPath<StagePoint, Double>) -> Double {
                let early = v * v * v * start[keyPath: part] + 3 * v * v * u * first[keyPath: part]
                return early + 3 * v * u * u * second[keyPath: part] + u * u * u * target[keyPath: part]
            }
            return StagePoint(mix(\.x), mix(\.y))
        }
        let before = StagePoint(letter.x, letter.y), place = curve(along)
        (letter.x, letter.y) = (place.x, place.y)
        let speed = min(place.distance(to: before) / max(seconds, 0.001) / 2600, 1)
        letter.scale.set(0.25 + 1.08 * power(1 - along, 0.8))
        (letter.wide, letter.tall) = (1 - 0.2 * speed, 1 + 0.3 * speed)
        for index in blobs.indices {
            let order = Double(index) / 9
            let at = curve(max(along - order * 0.17 * (1 - along * 0.35), 0))
            var blob = StageBlob()
            (blob.x, blob.y, blob.goal) = (at.x, at.y, at)
            blob.radius = max((44 * power(1 - order, 1.35) + 3) * (0.2 + 0.8 * power(1 - along, 0.7)), 2)
            blob.targetRadius = blob.radius
            blobs[index] = blob
        }
        sway = 8 * (1 - along) + 1
        if t >= 1 {
            self.letter = nil
            isVisible = false
            phase = .closed
        }
    }

    /// 時間で動くものがあるか(光の面は，止まっているときもゆっくり流れる)
    public var isLively: Bool {
        guard !isCalm else { return false }
        if phase != .open || left != nil || scene == .view || scene == .theme || energy > 0.02 || flash > 0.02 || !ripples.isEmpty || flood != nil || word.isMoving { return true }
        if now - entered < 1600 || now - flipped < 1200 { return true }
        if let renewed, now - renewed < 2200 { return true }
        if let notified, now - notified < 1000 { return true }
        return card.contains(where: \.isMoving) || day.isMoving || zoom.isMoving || united.isMoving
    }

    /// 次に起こすことまでの時間(ミリ秒)
    public var rest: Double? { agenda.next.map { max($0 - now, 0) } }

    /// 開いているページの中身の濃さとずれ(替わり目に，左へ流れて消える)
    public var content: (alpha: Double, shift: Double) {
        guard let left else { return (1, 0) }
        let t = clamped((now - left) / 200)
        return (1 - t * t, -26 * t * t)
    }

    // MARK: - 描く

    /// 奥の光の面．小さい画像を引き伸ばすだけなので，画面に出す側は，字や部品とは別の層にして GPU に任せられる
    public struct Backdrop {
        /// 窓のまわりににじむ光
        public var halo: (picture: StagePicture, area: StageRect)?
        /// 光の面と，その範囲．shape があれば，その折れ線の中だけに見せる．nil なら範囲の全体
        public var sky: (picture: StagePicture, area: StageRect, shape: [[StagePoint]]?)?
    }

    /// 奥の光の面を作る．paint より先に呼ぶ．area は描く所の全体
    public func backdrop(_ area: StageRect) -> Backdrop {
        let night = clamped(self.night.value)
        lines = []
        guard isVisible else { return Backdrop() }
        // 始まりの場面では，画面の広さに合わせて色を置く．窓に集まるときに，窓の広さへ戻る
        let wide = 1 + (max(area.width / Self.size.width, 1) - 1) * night, tall = 1 + (max(area.height / Self.size.height, 1) - 1) * night
        let light = StageLight(time: time, seed: seed, day: day.value, centerX: lightX.value, width: lightWidth.value * wide, height: 330 * tall, flash: flash)
        let flood = flood.map { StageFlood(x: $0.x, y: $0.y, radius: -320 + 1900 * (1 - power(1 - min($0.age / 1.35, 1), 2.4)), to: $0.to) }
        if night > 0.5 {
            let covered = sky.paintSky(area, cell: 24, light, ripples, colors, flood)
            return Backdrop(sky: (sky, covered, nil))
        }
        let shape = StageShape(blobs: blobs, united: united.value, sway: sway, time: time, seed: seed, ripples: ripples, shift: StagePoint(shiftX.value, shiftY.value), zoom: zoom.value)
        let glow = energy * 0.26 + (1 - united.value) * 0.12, isSettled = united.value >= 0.999
        let region = isSettled ? StageRect(130, 68, 940, 640) : StageRect(area.x - 20, area.y - 20, area.width + 40, area.height + 40)
        lines = shape.outline(region, cell: 11)
        let covered = sky.paintSky(region, cell: isSettled ? 12 : 14, light, ripples, colors, flood)
        return Backdrop(halo: glow > 0.008 ? paintHalo(area, shape, glow) : nil, sky: (sky, covered, lines))
    }

    /// 光の面の上に載せるもの: 縁の光・白い面・大きい字・始まりの帯・「あ」・ページの中身
    public func paint(_ canvas: any StageCanvas, _ area: StageRect) {
        let live = clamped(energy * 0.8 + (1 - united.value) * 0.75)
        if live > 0.05 { for line in lines { paintRim(canvas, line, live) } }
        let halfWidth = card[2].value, halfHeight = card[3].value
        if united.value > 0.6, halfWidth > 14, halfHeight > 14 {
            let rect = StageRect(card[0].value - halfWidth, card[1].value - halfHeight, halfWidth * 2, halfHeight * 2)
            canvas.softShadow(rect, corner: 18, blur: 18, drop: 4, strength: 0.3)
            canvas.fillRound(rect, radius: 18, Self.paper)
        }
        if phase != .closed { word.paint(canvas, faces, time: time) }
        ribbon?.paint(canvas)
        paintLetter(canvas)
        paintScene(canvas, area)
    }

    private func paintLetter(_ canvas: any StageCanvas) {
        guard var letter, let glyph = faces.heavy.glyph("あ") else { return }
        // 弧を描いて飛び始めるまでは，しずくの真ん中に載せる
        if (letter.flight ?? 0) < 0.62 {
            letter.x = blobs.map(\.x).reduce(0, +) / Double(blobs.count)
            letter.y = blobs.map(\.y).reduce(0, +) / Double(blobs.count)
        }
        let size = 66 * letter.scale.value, wide = size * letter.wide, tall = size * letter.tall
        canvas.fill(glyph.outline, .stretched(letter.x - glyph.advance / 2 * wide, letter.y + (faces.heavy.middle + 0.03) * tall, wide, tall), StageColor(1, 1, 1, letter.alpha))
    }

    /// 窓のまわりににじむ光
    private func paintHalo(_ area: StageRect, _ shape: StageShape, _ glow: Double) -> (picture: StagePicture, area: StageRect) {
        let cell = 26.0, columns = Int((area.width / cell).rounded(.up)) + 1, rows = Int((area.height / cell).rounded(.up)) + 1
        halo.resize(columns, rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let at = StagePoint(area.x + (Double(column) + 0.5) * cell, area.y + (Double(row) + 0.5) * cell)
                let strength = exponential(-max(shape.distance(at), 0) * 0.012) * glow
                let color = colors[1].mixed(colors[2], 0.5 + 0.5 * sine(at.x * 0.004 + time))
                halo.set(column, row, color.red, color.green, color.blue, strength)
            }
        }
        return (halo, StageRect(area.x, area.y, Double(columns) * cell, Double(rows) * cell))
    }

    /// 縁の，光の当たる側を細く明るくする
    private func paintRim(_ canvas: any StageCanvas, _ line: [StagePoint], _ live: Double) {
        let count = line.count
        // 折れ線の回る向き(囲む面積の符号)から，外向きを決める
        let around = line.indices.reduce(0.0) { sum, index in
            let next = line[(index + 1) % count]
            return sum + line[index].x * next.y - next.x * line[index].y
        }
        let side = around > 0 ? 1.0 : -1
        for index in line.indices {
            let from = line[index], to = line[(index + 1) % count], length = from.distance(to: to)
            guard (0.5...60).contains(length) else { continue }
            let outX = (to.y - from.y) / length * side, outY = -(to.x - from.x) / length * side
            let facing = max(-0.45 * outX - 0.89 * outY, 0), alpha = facing * facing * 0.3 * live
            guard alpha > 0.015 else { continue }
            var color = colors[3].mixed(StageColor(1, 1, 1), 0.5)
            color.alpha = alpha
            canvas.stroke([StagePoint(from.x - outX * 1.5, from.y - outY * 1.5), StagePoint(to.x - outX * 1.5, to.y - outY * 1.5)], width: 3, color)
        }
    }
}
