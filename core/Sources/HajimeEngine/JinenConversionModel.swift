// azooKey の fork を組み込むときだけ(Package.swift の trait AzooKey)
#if AzooKey
import Foundation
import HajimeDomain
import KanaKanjiConverterModule

/// jinen を，合議の口(ConversionModel)につなぐ
public final class JinenConversionModel: ConversionModel {
    private let jinen: ExperimentalJinen

    public init(url: URL) throws {
        jinen = try ExperimentalJinen(modelURL: url)
    }

    public func beginConversion(reading: String, leftContext: String, draft: String?) -> ModelConversion? {
        jinen.beginConversion(reading: reading, leftContext: leftContext, maximumLeftContextLength: DefaultSettings.maximumLeftContextLength, draft: draft)
            .map { ModelConversion(progress: $0) }
    }

    public func advance(_ conversion: inout ModelConversion) {
        guard var progress = conversion.progress as? ExperimentalJinen.ConversionProgress else {
            conversion.state = .failed
            return
        }
        jinen.advance(&progress)
        conversion.progress = progress
        switch progress.state {
        case .running: conversion.state = .running
        case .finished(let result): conversion.state = .finished(result?.text)
        case .failed: conversion.state = .failed
        }
    }

    public func logProbabilities(of texts: [String], reading: String, leftContext: String) -> [Double?] {
        jinen.score(texts, reading: reading, leftContext: leftContext, maximumLeftContextLength: DefaultSettings.maximumLeftContextLength).map { $0.map(Double.init) }
    }

    public func preload(leftContext: String, shouldStop: () -> Bool) {
        jinen.preload(leftContext: leftContext, maximumLeftContextLength: DefaultSettings.maximumLeftContextLength, shouldStop: shouldStop)
    }
}
#endif
