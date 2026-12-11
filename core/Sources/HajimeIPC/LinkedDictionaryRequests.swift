import Foundation
import HajimeApplication
import HajimeDomain

/// 設定の画面から頼まれる，リンクした辞書(LinkedDictionary)の一覧の読み書き．
///
/// どの操作も，変えたあとの一覧と状態を返す．一覧を変えられなかったときは理由(linkedDictionaryFailed)を返す．
/// ファイルを読めなかった理由は失敗ではなく，辞書ごとの状態(failure)に入れて返す．
///
/// 一覧を読む・リンクを外す操作はファイルに触れないので，すぐに答える．リンクする・有効と無効を切り替える・読み直す操作は
/// ファイルを読む．つながらないネットワークドライブなどでは時間がかかるので，ファイルの読み書きの要求と同じく
/// EngineService.reply が .later を返し，接続のスレッドで待つ(メインスレッドは止めないので，入力の処理は続く)．同時に動かすのは 1 つだけ
extension EngineService {
    /// すぐに答えられる要求(一覧を読む・リンクを外す)に答える．リンクした辞書の要求でなければ nil
    func linkedDictionaryResponse(for request: WireRequestBody) -> WireResponseBody? {
        switch request {
        case .readLinkedDictionaries, .removeLinkedDictionary:
            break
        case .addLinkedDictionary, .setLinkedDictionaryEnabled, .reloadLinkedDictionaries:
            // ファイルを読む要求は reply で受ける(時間がかかるので，答えるのを待つ形にする)
            return .error(code: .malformed)
        default:
            return nil
        }
        guard let linkedDictionaries else { return .error(code: .malformed) }
        if case .removeLinkedDictionary(let id) = request {
            do throws(LinkedDictionaries.EditFailure) {
                try linkedDictionaries.remove(id: id)
            } catch {
                return .linkedDictionaryFailed(reason: WireLinkedDictionaryEditFailure(error))
            }
        }
        return Self.list(of: linkedDictionaries)
    }

    /// ファイルを読む要求(リンクする・有効と無効を切り替える・読み直す)の仕事．終えたあとの一覧と状態か，一覧を変えられなかった理由を返す．
    /// それ以外の要求は nil
    func linkedDictionaryWork(for request: WireRequestBody) -> (@MainActor (LinkedDictionaries) async -> WireResponseBody)? {
        switch request {
        case .addLinkedDictionary, .setLinkedDictionaryEnabled, .reloadLinkedDictionaries:
            break
        default:
            return nil
        }
        return { linkedDictionaries in
            do throws(LinkedDictionaries.EditFailure) {
                switch request {
                case .addLinkedDictionary(let path):
                    try await linkedDictionaries.add(path: path)
                case .setLinkedDictionaryEnabled(let id, let enabled):
                    try await linkedDictionaries.setEnabled(enabled, id: id)
                default:
                    await linkedDictionaries.reload()
                }
            } catch {
                return .linkedDictionaryFailed(reason: WireLinkedDictionaryEditFailure(error))
            }
            return Self.list(of: linkedDictionaries)
        }
    }

    private static func list(of linkedDictionaries: LinkedDictionaries) -> WireResponseBody {
        .linkedDictionaries(dictionaries: linkedDictionaries.dictionaries.map { WireLinkedDictionaryInfo($0, status: linkedDictionaries.status(of: $0.id)) },
                            limit: UInt32(clamping: DefaultSettings.maximumLinkedDictionaries))
    }
}

extension WireLinkedDictionaryInfo {
    init(_ dictionary: LinkedDictionary, status: LinkedDictionaryStatus?) {
        self.init(
            id: dictionary.id,
            path: dictionary.path,
            isEnabled: dictionary.isEnabled,
            entryCount: UInt32(clamping: status?.entryCount ?? 0),
            skippedLineCount: UInt32(clamping: status?.skippedLineCount ?? 0),
            lastReadAt: status?.lastReadAt.map { ISO8601DateFormatter().string(from: $0) },
            failure: status?.failure.map(WireLinkedDictionaryFailure.init)
        )
    }
}

extension WireLinkedDictionaryFailure {
    init(_ failure: LinkedDictionaryFailure) {
        switch failure {
        case .invalidPath: self = .invalidPath
        case .missing: self = .missing
        case .unreadable: self = .unreadable
        case .tooLarge: self = .tooLarge
        case .tooManyEntries: self = .tooManyEntries
        }
    }
}

extension WireLinkedDictionaryEditFailure {
    init(_ failure: LinkedDictionaries.EditFailure) {
        switch failure {
        case .invalidPath: self = .invalidPath
        case .alreadyLinked: self = .alreadyLinked
        case .tooMany: self = .tooMany
        case .unknownDictionary: self = .unknownDictionary
        case .writeFailed: self = .writeFailed
        }
    }
}
