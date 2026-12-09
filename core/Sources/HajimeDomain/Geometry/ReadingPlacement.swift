/// 入力中の読みの窓(R-31)を置く規則．組み立て中の文字の行のすぐ上に，行の頭と左をそろえて置く．
/// 候補の窓・予測の窓・モード表示・語の意味の吹き出し・入力位置の下の案内と，組み立て中の文字そのものには重ねない．
public enum ReadingPlacement {
    /// - Parameters:
    ///   - line: 組み立て中の文字の行の長方形(左端は組み立て中の文字の頭．アプリが頭を教えなければ入力位置)
    ///   - size: 読みの窓の大きさ(x と y は使わない)
    ///   - screen: 入力位置がある画面の，使える範囲
    ///   - gap: 行やほかの窓とのあいだ
    ///   - occupied: 出しているほかの窓の長方形(候補の窓・予測の窓・モード表示・吹き出し・案内)
    /// - Returns: 読みの窓の左下の座標．どこにも重ねずに置けなければ nil(窓を出さない)
    ///
    /// 置く場所は，次の順に探して，はじめに見つかった空いている所にする．
    /// 1. 行のすぐ上  2. 行のすぐ下(候補の窓を上に出しているときなど)
    /// 3. 行の上の，ふさいでいる窓のさらに上  4. 行の下の，ふさいでいる窓のさらに下
    /// 左右は画面の中に収める(上か下に置くので，左右にずらしても行には重ならない)
    public static func origin(line: Rect, size: Rect, screen: Rect, gap: Double, occupied: [Rect]) -> (x: Double, y: Double)? {
        guard size.width <= screen.width, size.height <= screen.height else { return nil }
        let x = min(max(line.x, screen.x), screen.maxX - size.width)
        let blocking = { (y: Double) in
            occupied.filter { intersects(Rect(x: x, y: y, width: size.width, height: size.height), $0, gap: gap) }
        }
        let fits = { (y: Double) in y >= screen.y && y + size.height <= screen.maxY && blocking(y).isEmpty }
        let above = line.maxY + gap
        let below = line.y - gap - size.height
        if fits(above) { return (x, above) }
        if fits(below) { return (x, below) }
        // ふさいでいる窓があるあいだ，その先へずらす(ずらすたびに行から離れるので，窓の数だけで終わる)
        var higher = above
        var lower = below
        for _ in occupied {
            if let top = blocking(higher).map(\.maxY).max() { higher = top + gap }
            if let bottom = blocking(lower).map(\.y).min() { lower = bottom - gap - size.height }
        }
        if fits(higher) { return (x, higher) }
        if fits(lower) { return (x, lower) }
        return nil
    }

    /// 2 つの長方形が，あいだを gap より空けずに重なるか
    private static func intersects(_ first: Rect, _ second: Rect, gap: Double) -> Bool {
        first.x < second.maxX + gap && second.x < first.maxX + gap && first.y < second.maxY + gap && second.y < first.maxY + gap
    }
}
