import HajimeDomain

// 入力した文字・読み・候補を持つ型は，ログに出す表示(description・debugDescription)で中身を伏せ，長さと数だけを出す
// (docs/dev/SECURITY-MODEL.md)．String(describing:) や print で中身が漏れないようにするため

extension ClientAction: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String {
        switch self {
        case .commit(let text): "commit(length: \(text.count))"
        case .setMarkedText(let marked): "setMarkedText(\(marked))"
        case .showCandidates(let panel): "showCandidates(entries: \(panel.entries.count))"
        case .showLattice(let panel): "showLattice(columns: \(panel.columns.count))"
        case .hideCandidates: "hideCandidates"
        case .showModeIndicator(let mode): "showModeIndicator(\(mode))"
        case .selectMode(let mode): "selectMode(\(mode))"
        case .selectInputStyle(let style): "selectInputStyle(\(style))"
        case .showNote(let note): "showNote(\(note.tone.rawValue), length: \(note.text.count))"
        case .showPrediction(let prediction): "showPrediction(\(prediction.map(String.init(describing:)) ?? "nil"))"
        case .showReading(let reading): "showReading(length: \(reading.map { String($0.count) } ?? "nil"))"
        case .replacePrecedingText(let length): "replacePrecedingText(length: \(length))"
        case .openSettings: "openSettings"
        // 語と読みは入力内容なので，あるかどうかだけを出す
        case .openWordRegistration(let word, _): "openWordRegistration(hasWord: \(word != nil))"
        case .openUserDictionary: "openUserDictionary"
        case .openMenu: "openMenu"
        case .toggleLiveConversion: "toggleLiveConversion"
        case .showHandwriting: "showHandwriting"
        case .showPalette(let panel): "showPalette(\(panel))"
        case .hidePalette: "hidePalette"
        case .awaitCorrections: "awaitCorrections"
        case .requestReconversion: "requestReconversion"
        case .runCommand(let command): "runCommand(\(command))"
        case .sendKey(let event): "sendKey(\(event))"
        }
    }

    public var debugDescription: String { description }
}

extension KeyResult: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "KeyResult(handled: \(handled), actions: \(actions))" }
    public var debugDescription: String { description }
}

extension Prediction: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "Prediction(typed: \(typed.count), completion: \(completion.count))" }
    public var debugDescription: String { description }
}

extension MarkedText: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "MarkedText(segments: \(segments.count), length: \(text.count))" }
    public var debugDescription: String { description }
}

extension CandidateSelection: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String { "CandidateSelection(candidates: \(candidates.count))" }
    var debugDescription: String { description }
}

extension CandidatePanel: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "CandidatePanel(entries: \(entries.count), position: \(position)/\(total))" }
    public var debugDescription: String { description }
}

extension LatticePanel: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "LatticePanel(columns: \(columns.count))" }
    public var debugDescription: String { description }
}

extension MarkedText.Segment: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "Segment(length: \(text.count), style: \(style))" }
    public var debugDescription: String { description }
}

extension CandidatePanel.Entry: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "Entry(length: \(text.count))" }
    public var debugDescription: String { description }
}

extension LatticePanel.Column: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "Column(length: \(text.count), alternatives: \(alternatives.count))" }
    public var debugDescription: String { description }
}

extension LatticePanel.Column.Split: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "Split(pieces: \(pieces.count))" }
    public var debugDescription: String { description }
}

extension EnglishWordCorrector.Correction: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String { "Correction(keysLength: \(keys.count), wordLength: \(word.count))" }
    var debugDescription: String { description }
}
