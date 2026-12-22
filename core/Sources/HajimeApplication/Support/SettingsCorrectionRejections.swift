import Foundation
import HajimeDomain

/// 戻した補正を，設定の補正の「直さない語句」に入れる．入れた語句は設定の画面で消せる．
/// 選び直した綴りは，設定の「いつも英語」か「いつも日本語」に入れる
@MainActor
public final class SettingsCorrectionRejections: CorrectionRejectionRecording {
    private let settings: any SettingsStoring

    public init(settings: any SettingsStoring) {
        self.settings = settings
    }

    public func recordRejected(phrase: String) -> Bool {
        let phrase = phrase.trimmingCharacters(in: .whitespaces)
        guard !phrase.isEmpty, phrase.count <= DefaultSettings.maximumExceptionLength,
            !settings.current.correction.exceptions.contains(phrase),
            settings.current.correction.exceptions.count < DefaultSettings.maximumCorrectionRules else { return false }
        do {
            try settings.update { $0.correction.exceptions.append(phrase) }
            return true
        } catch {
            // 書けなくても入力は続ける(この入力では戻したまま)
            return false
        }
    }

    public func recordSpelling(of word: String, as language: WordLanguage) {
        let word = word.lowercased(), current = settings.current.wordLanguage
        let listed = language == .english ? current.englishWords : current.japaneseWords
        guard WordLanguageSettings.isValidWord(word), !listed.contains(word), listed.count < DefaultSettings.maximumWordLanguageEntries else { return }
        // 書けなくても入力は続ける
        try? settings.update { settings in
            switch language {
            case .english: settings.wordLanguage.englishWords.append(word)
            case .japanese: settings.wordLanguage.japaneseWords.append(word)
            }
            settings.wordLanguage.removeFromOtherList([word], addedTo: language)
        }
    }
}
