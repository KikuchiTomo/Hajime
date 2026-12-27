/// いくつかのトークンの並びを，先頭の共通の部分を 1 つにまとめた木にしたもの(InferenceSession.continuationLogProbabilities が使う)．
/// 節は作った順に並べるので，親は必ず子より前にある
struct ContinuationTree {
    struct Node {
        var token: Int32
        /// 並びの中の位置(0 から)
        var depth: Int
        /// 親の節(並びの最初のトークンなら nil)
        var parent: Int?
        var hasChildren = false
    }

    private(set) var nodes: [Node] = []
    /// 並びごとの，各トークンの節
    private(set) var leafPath: [[Int]] = []

    init(_ sequences: [[Int32]]) {
        var children: [Int?: [Int32: Int]] = [:]
        for sequence in sequences {
            var parent: Int?
            var path: [Int] = []
            path.reserveCapacity(sequence.count)
            for (depth, token) in sequence.enumerated() {
                if let existing = children[parent]?[token] {
                    parent = existing
                } else {
                    let index = nodes.count
                    nodes.append(Node(token: token, depth: depth, parent: parent))
                    if let parent { nodes[parent].hasChildren = true }
                    children[parent, default: [:]][token] = index
                    parent = index
                }
                // ここで parent は今のトークンの節
                path.append(parent ?? 0)
            }
            leafPath.append(path)
        }
    }

    /// 根から節 index までの節(祖先と自分．番号の小さい順 = 並びの順)
    func path(to index: Int) -> [Int] {
        var result: [Int] = []
        var current: Int? = index
        while let node = current {
            result.append(node)
            current = nodes[node].parent
        }
        return result.reversed()
    }
}
