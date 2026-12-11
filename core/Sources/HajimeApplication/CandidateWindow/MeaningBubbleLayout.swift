/// 語の意味の吹き出し(R-08)の置き方と形．候補のウィンドウとは別の小さなウィンドウで，三角で選んでいる候補の行の縦の真ん中を指す．
///
/// - 三角の頂点は，選んでいる行の右の端から gap(inline)の所に置く．吹き出しは候補のウィンドウの空いている所に重ねてよいが，
///   ほかの候補・幹の文節・足元の案内・入力中の文字(obstacles)は覆わない
/// - 縦は，吹き出しの上の端を候補のウィンドウの上の端にそろえ，三角だけを動かして行を指す(候補を移っても吹き出しは動かない)．
///   三角が行に届かないとき(下のほうの行を選んでいて吹き出しが短いとき)だけ，届くところまで下げる．三角は角の丸みにはかけない
/// - 覆ってしまう物があれば上か下へ寄せる．ただし候補のウィンドウの上の端より上には出さない．画面の上下の端からは screenMargin の内側
/// - ウィンドウの上の端より上に出さない置き方が無いとき(ウィンドウが入力位置の上にあって吹き出しがウィンドウより高いときなど)だけ，
///   入力中の文字やほかの候補を覆わないようにウィンドウの上の端より上へ寄せる
/// - 行の右に置けなければ(画面の右に入らない・寄せても覆う・三角が行に届かない)，候補のウィンドウの右の外，それも無理ならウィンドウの左の外に置く
/// - どれにも入らなければ(画面の端の近くの幅の広いウィンドウなど)，ウィンドウの中の，選んでいる行の文字のすぐ右に置く(inside)．
///   このときは行の背景ではなく文字の範囲で覆わない物を見る(ほかの候補の文字・タグ・足元の案内は覆わない)
/// - 枠線は本体と三角を 1 本でなぞる(outline)
///
/// 座標は上が y の小さい側(画面の上の端が 0 に近い)．macOS は画面の座標(下が y の小さい側)から直して使う．
/// Windows の候補ウィンドウ(scene::bubble)は同じ決め方を Rust で持つ
public struct MeaningBubbleLayout: Sendable, Equatable {
    public typealias Box = MeaningCardLayout.Box

    public enum Side: Sendable, Equatable {
        /// 候補のウィンドウの右(三角は本体の左の辺)
        case right
        /// 候補のウィンドウの左(三角は本体の右の辺)
        case left
    }

    public struct Metrics: Sendable, Equatable {
        /// 本体の幅(枠線を含み，三角を除く)
        public var width: Double
        public var padding: Double
        public var radius: Double
        public var pointerLength: Double
        public var pointerWidth: Double
        /// 候補のウィンドウの枠線と三角の頂点のあいだ
        public var gap: Double
        /// 画面の端に寄せたときの，吹き出しの端と画面の端のあいだ
        public var screenMargin: Double

        public init(width: Double, padding: Double, radius: Double, pointerLength: Double, pointerWidth: Double, gap: Double, screenMargin: Double) {
            self.width = width
            self.padding = padding
            self.radius = radius
            self.pointerLength = pointerLength
            self.pointerWidth = pointerWidth
            self.gap = gap
            self.screenMargin = screenMargin
        }

        /// rounded は角丸のテーマか(platinum と desk は角を丸めない)
        public static func tokens(rounded: Bool) -> Metrics {
            Metrics(width: LayoutTokens.Bubble.width, padding: LayoutTokens.Bubble.padding, radius: rounded ? LayoutTokens.Bubble.radius : 0,
                    pointerLength: LayoutTokens.Bubble.pointerLength, pointerWidth: LayoutTokens.Bubble.pointerWidth,
                    gap: LayoutTokens.Bubble.gap, screenMargin: LayoutTokens.Bubble.screenMargin)
        }
    }

    public var side: Side
    /// ウィンドウ(本体と三角)の枠．画面の座標
    public var window: Box
    /// 本体の枠．ウィンドウの中の座標
    public var body: Box
    /// 三角の頂点の y．ウィンドウの中の座標
    public var pointerY: Double

    /// ウィンドウの中に置くときに使う，選んでいる行の文字の範囲と，文字の範囲で見た覆わない物(どれも画面の座標)
    public struct Inside: Sendable, Equatable {
        /// 選んでいる候補の行の，番号から文字の終わりまで
        public var content: Box
        /// ほかの候補の文字とタグ・文字種の行・足元の区切りの線から下・入力中の文字
        public var obstacles: [Box]

        public init(content: Box, obstacles: [Box]) {
            self.content = content
            self.obstacles = obstacles
        }
    }

    /// - Parameters:
    ///   - row: 選んでいる候補の行の背景(画面の座標)．三角はこの行の縦の真ん中を指す
    ///   - window: 候補のウィンドウの本体の枠(画面の座標)
    ///   - size: 本体の大きさ
    ///   - screen: 画面の使える範囲
    ///   - obstacles: 覆わない物(ほかの候補・幹の文節・足元の案内・入力中の文字．画面の座標)
    ///   - inside: ウィンドウの中の行の文字のすぐ右に置くときの範囲(一覧だけ．無ければウィンドウの中には置かない)
    public init(row: Box, window candidate: Box, size: (width: Double, height: Double), screen: Box, obstacles: [Box],
                inside: Inside? = nil, metrics: Metrics) {
        let screen = Box(x: screen.x + metrics.screenMargin, y: screen.y + metrics.screenMargin,
                         width: screen.width - metrics.screenMargin * 2, height: screen.height - metrics.screenMargin * 2)
        let windowWidth = size.width + metrics.pointerLength
        let targetY = row.midY
        let half = metrics.pointerWidth / 2
        let pointerRange = (metrics.radius + half)...(size.height - metrics.radius - half)
        // 上の端は候補のウィンドウの上の端．三角が行に届かなければ，届くところまで下げる
        let preferredY = max(candidate.y, targetY - pointerRange.upperBound)
        // x(ウィンドウの左の端)に置いたときの縦の位置と三角の位置．覆う物があれば上か下へ寄せる．置けなければ nil．
        // 吹き出しの上の端は floor より上に出さない
        func vertical(at x: Double, floor: Double, avoiding obstacles: [Box]) -> (y: Double, pointer: Double)? {
            guard x >= screen.x, x + windowWidth <= screen.maxX else { return nil }
            var top = max(screen.y, floor), bottom = screen.maxY
            // floor より上にある物(入力中の文字の行など)は，floor で止めるだけで覆わないので見ない．
            // 見ると，ウィンドウと入力中の文字のあいだが gap より狭いときに，吹き出しだけがウィンドウの上の端より下がる
            for obstacle in obstacles where obstacle.x < x + windowWidth && x < obstacle.maxX && obstacle.maxY > floor {
                if obstacle.y >= targetY {
                    bottom = min(bottom, obstacle.y - metrics.gap)
                } else if obstacle.maxY <= targetY {
                    top = max(top, obstacle.maxY + metrics.gap)
                } else {
                    return nil
                }
            }
            guard bottom - top >= size.height else { return nil }
            let y = min(max(preferredY, top), bottom - size.height)
            guard pointerRange.contains(targetY - y) else { return nil }
            return (y, targetY - y)
        }
        let besideRow = (Side.right, row.maxX + metrics.gap)
        let outsideRight = (Side.right, candidate.maxX + metrics.gap)
        let outsideLeft = (Side.left, candidate.x - metrics.gap - windowWidth)
        // ウィンドウの外に置けなければ，ウィンドウの中の行の文字のすぐ右(文字の範囲で覆わない物を見る)
        let choices: [(side: Side, x: Double, obstacles: [Box])] = [(besideRow.0, besideRow.1, obstacles), (outsideRight.0, outsideRight.1, obstacles),
                                                                    (outsideLeft.0, outsideLeft.1, obstacles)]
            + (inside.map { [(Side.right, $0.content.maxX + metrics.gap, $0.obstacles)] } ?? [])
        // まずウィンドウの上の端より上に出さない置き方を探し，無ければ上に出してよい置き方を探す
        let found = [candidate.y, screen.y].lazy.flatMap { floor in
            choices.lazy.compactMap { choice in
                vertical(at: choice.x, floor: floor, avoiding: choice.obstacles).map { (choice.side, choice.x, $0.y, $0.pointer) }
            }
        }.first
        // どこにも置けなければ，候補のウィンドウの右の外に置いて画面の中へ寄せる(三角は角の丸みにかけない範囲で行を指す)
        let (side, x, y, pointer) = found ?? {
            let x = max(min(outsideRight.1, screen.maxX - windowWidth), screen.x)
            let y = max(min(preferredY, screen.maxY - size.height), screen.y)
            return (Side.right, x, y, min(max(targetY - y, pointerRange.lowerBound), pointerRange.upperBound))
        }()
        self.side = side
        self.window = Box(x: x.rounded(), y: y.rounded(), width: windowWidth, height: size.height)
        body = Box(x: side == .right ? metrics.pointerLength : 0, y: 0, width: size.width, height: size.height)
        pointerY = pointer.rounded()
    }

    /// 枠線がなぞる点．本体の角は丸め(corner)，三角は 3 つの点でとがらせる．
    /// 線の太さ stroke の半分だけ内側を通し，線をピクセルにそろえる．左上の角の終わりから時計回り
    public enum Segment: Sendable, Equatable {
        case line(x: Double, y: Double)
        /// 角の丸み．corner は角の点，to は曲がり終える点(半径 radius)
        case corner(cornerX: Double, cornerY: Double, toX: Double, toY: Double, radius: Double)
    }

    public func outline(metrics: Metrics, stroke: Double) -> (startX: Double, startY: Double, segments: [Segment]) {
        let half = stroke / 2
        let left = body.x + half, right = body.maxX - half, top = body.y + half, bottom = body.maxY - half
        let radius = max(metrics.radius - half, 0)
        let tipHalf = metrics.pointerWidth / 2
        var segments: [Segment] = [.line(x: right - radius, y: top)]
        segments.append(.corner(cornerX: right, cornerY: top, toX: right, toY: top + radius, radius: radius))
        if side == .left {
            segments += [.line(x: right, y: pointerY - tipHalf), .line(x: right + metrics.pointerLength, y: pointerY), .line(x: right, y: pointerY + tipHalf)]
        }
        segments.append(.line(x: right, y: bottom - radius))
        segments.append(.corner(cornerX: right, cornerY: bottom, toX: right - radius, toY: bottom, radius: radius))
        segments.append(.line(x: left + radius, y: bottom))
        segments.append(.corner(cornerX: left, cornerY: bottom, toX: left, toY: bottom - radius, radius: radius))
        if side == .right {
            segments += [.line(x: left, y: pointerY + tipHalf), .line(x: left - metrics.pointerLength, y: pointerY), .line(x: left, y: pointerY - tipHalf)]
        }
        segments.append(.line(x: left, y: top + radius))
        segments.append(.corner(cornerX: left, cornerY: top, toX: left + radius, toY: top, radius: radius))
        return (left + radius, top, segments)
    }
}
