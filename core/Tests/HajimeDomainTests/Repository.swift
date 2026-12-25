import Foundation
import HajimeDomain
import Testing

/// 試験で読む，リポジトリの中のファイル
enum Repository {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}

extension StageFaces {
    /// design/onboarding/fonts の書体(アプリに同梱するものと同じ)
    static func repository() throws -> StageFaces {
        func bytes(_ weight: String) throws -> [UInt8] {
            [UInt8](try Data(contentsOf: Repository.root.appendingPathComponent("design/onboarding/fonts/LINESeedJP-\(weight).subset.ttf")))
        }
        return try #require(StageFaces(heavy: bytes("ExtraBold"), bold: bytes("Bold")))
    }
}
