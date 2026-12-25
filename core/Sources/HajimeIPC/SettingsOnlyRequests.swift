extension WireRequestBody {
    /// 設定の画面からの接続だけで受ける要求か．
    ///
    /// エンジンにつなぐのは，入力先のアプリに読み込まれた DLL(Linux は Fcitx 5 のアドオンと IBus のエンジン)，候補ウィンドウ，設定の画面，コマンド(hajime-ime)の 4 種類．
    /// 入力先のアプリにはサンドボックスで動くものもあり，アプリ自身はファイルを読み書きできなくても，エンジンにつなげば頼めてしまう．
    /// 設定とユーザー辞書の読み書き，渡したパスのファイルの読み書き，同期，記録の消去は，入力の処理では使わないので，設定の画面からだけ受ける．
    /// 要求を足したら，どちらに当たるかをここで決める(default を書かない)
    var isForSettingsApp: Bool {
        switch self {
        case .hello, .progress, .openSession, .openClientSession, .closeSession, .key, .keyReleased, .setMode, .activate, .deactivate, .abandon, .wake, .openHandwriting, .openPalette,
             .requestReconversion, .reconvert, .caret, .readSettings, .menu, .openWordRegistration, .handwritingChosen, .handwritingClosed, .chooseCandidate, .choosePalette,
             .branchLayout, .announce:
            false
        case .writeSettings, .readSettingsFields, .writeSettingsFields, .readKeymapPreset, .checkKeymap, .checkCustomTheme,
             .readSymbolItems, .saveSymbolRule, .removeSymbolRules, .previewLanguage, .previewMacros,
             .resetLearning, .readLearned, .removeLearned, .readUsage, .resetUsage, .resetPaletteHistory,
             .readUserDictionary, .addUserDictionaryEntry, .removeUserDictionaryEntry, .mergeUserDictionary, .importUserDictionary, .exportUserDictionary,
             .takeWordRegistration, .importDictionary, .removeDictionary, .importAssociationDictionary, .removeAssociationDictionary,
             .readTargets, .readLinkedDictionaries, .addLinkedDictionary, .removeLinkedDictionary, .setLinkedDictionaryEnabled, .reloadLinkedDictionaries,
             .readExtraVocabulary, .installExtraVocabulary, .removeExtraVocabulary,
             .exportSettings, .importSettings, .importProfileRules, .exportProfileRules, .importRuleList, .exportRuleList, .readKeymapFile, .exportKeymap, .previewImport,
             .readSync, .setSyncFolder, .setSyncEnabled, .setSyncScope, .setSyncLocalField, .syncNow,
             .readControlStatus, .selectMode:
            true
        }
    }

    /// コマンド(hajime-ime．R-40)からの接続で受ける要求か．コマンドが使うものだけを受け，ファイルのパスを渡す要求やキーは受けない．
    /// 足した要求は，ここに書くまで受けない
    var isForCommand: Bool {
        switch self {
        case .hello, .progress, .readControlStatus, .selectMode, .readSettingsFields, .writeSettingsFields,
             .readUserDictionary, .addUserDictionaryEntry, .removeUserDictionaryEntry, .mergeUserDictionary:
            true
        default:
            false
        }
    }
}
