import HajimeDomain

extension Settings {
    /// Zenzai と jinen を使う設定．既定では Zenzai と jinen を使わないので，渡したモデルを使う試験はこれを当てる
    static var zenzaiAndJinen: Settings {
        var settings = DefaultSettings.settings
        settings.zenzaiEnabled = true
        settings.jinenEnabled = true
        return settings
    }
}
