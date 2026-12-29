//
//  PolicyNamingTests.swift
//  Role: a non-default policy is named in full,
//        nil fields and arrays included, on one line; the proposer names its Currie rates and its policy. The default adds nothing.
//

import Foundation
import Testing
import SpectroCore
import SpectroEDX

struct PolicyNamingTests {

    // MARK: Finding 1, QuantificationPolicy.footerLine

    @Test func testFooterNamesANilFieldAndWritesArraysAndBoolsOnOneLine() throws {
        // A field that is nil by default is named when it is set, and one side's absent key reads `nil` (the encoder leaves a nil key out,
        // which the first version took for "unchanged").
        let alRef = QuantificationPolicy(abundance: AbundancePolicy(fallbackReference: "Al"))
        #expect(alRef.footerLine == "policy (non-default): abundance.fallbackReference = Al")
        #expect(PolicyDifference.paths(["a": 1], ["a": 1, "b": "Al"]).map { "\($0.path) = \($0.value)" } == ["b = nil"])
        // An array is `[5, 4]` on one line; a Bool is true / false.
        let odd = QuantificationPolicy(fit: FitPolicy(continuumOrders: [5, 4], continuumNonNegative: false, escapePeaks: false))
        let line = odd.footerLine ?? ""
        #expect(line == "policy (non-default): fit.continuumNonNegative = false, fit.continuumOrders = [5, 4], fit.escapePeaks = false", Comment(rawValue: line))
        #expect(!line.contains("\n"))
        // A nil that becomes a value is named with the value: `{...}` for the detector layers; the unchanged fields stay out.
        let eff = QuantificationPolicy(fit: FitPolicy(continuumEfficiency: DetectorLayers(goldNm: 20)))
        let effLine = eff.footerLine ?? ""
        #expect(effLine.hasPrefix("policy (non-default): fit.continuumEfficiency = {"), Comment(rawValue: effLine))
        #expect(effLine.contains("goldNm: 20") && !effLine.contains("abundance") && !effLine.contains("\n"), Comment(rawValue: effLine))
        // A number inside a nested struct and a Bool together, in sorted order, nothing unchanged named.
        let mix = QuantificationPolicy(fit: FitPolicy(fitFromKeV: 1, escapePeaks: false),
                                       abundance: AbundancePolicy(detector: DetectorLayers(aluminiumNm: 30), singleLine: .exspyHundredPercent))
        #expect(mix.footerLine == "policy (non-default): abundance.detector.aluminiumNm = 30, abundance.singleLine = exspyHundredPercent, fit.escapePeaks = false, fit.fitFromKeV = 1")
        // The default adds no line.
        #expect(QuantificationPolicy.default.footerLine == nil && QuantificationPolicy().footerLine == nil)
    }

    // MARK: Finding 2, the proposer's notes

    private static let axis = EnergyAxis(offset: 0, scale: 0.01, size: 1100)
    private static let energies = (0..<axis.size).map { axis.energy(ofChannel: $0) }

    private static func counts() -> [Double] {
        var out = energies.map { e -> Double in
            let x = max(e, 0.05)
            return e >= 0.2 ? 10 * (60 * max(200 - e, 0) / x * exp(-pow(0.30 / x, 3)) * 0.02 + 0.5) : 0
        }
        let g = EDSLineModel.build(elements: ["Al"], axis: axis, beamEnergy: 200, resolutionMnKaEV: 130).groups.first { $0.id == "Al_Ka" }!
        let col = EDSLineModel.column(of: g.lines, energies: energies, scale: axis.scale)
        for i in out.indices { out[i] += 90000 * col[i] }
        return out
    }

    private static func notes(_ policy: ProposerPolicy) throws -> [String] {
        let s = FitSettings.standard(elements: ["Al"], axis: axis, resolutionMnKaEV: 130, beamEnergy: 200)
        return try ElementProposer(policy: policy).propose(counts: counts(), axis: axis, settings: s).notes
    }

    /// 0.11.0: the note moved into the identification note (the "Detection:" line is gone); the rates are written as before.
    @Test func testDetectionNoteGivesBothCurieRatesAndTheDefaultTextIsUnchanged() throws {
        func detection(_ c: Currie) throws -> String { try #require(Self.notes(ProposerPolicy(currie: c)).first { $0.hasPrefix("Identification: ") }) }
        let tail = ", \u{03C3}\u{2080} from the fit's own variance with it absent)"
        let head = "with its area at or above Currie L_D ("
        #expect(try detection(.standard).contains(head + "\u{03B1} = \u{03B2} = 0.05" + tail))
        #expect(try detection(Currie(alpha: 0.01, beta: 0.01)).contains(head + "\u{03B1} = \u{03B2} = 0.01" + tail))
        // Two different rates are both named, with the digits the caller gave (0.005 was printed as 0.01; two decimals stay where they give the rate back, as today).
        #expect(try detection(Currie(alpha: 0.005, beta: 0.2)).contains(head + "\u{03B1} = 0.005, \u{03B2} = 0.20" + tail))
        #expect(try detection(Currie(alpha: 0.05, beta: 0.1)).contains(head + "\u{03B1} = 0.05, \u{03B2} = 0.10" + tail))
        // Equal rates that two decimals would round are not rounded.
        #expect(try detection(Currie(alpha: 0.005, beta: 0.005)).contains(head + "\u{03B1} = \u{03B2} = 0.005" + tail))
    }

    @Test func testNonDefaultProposerPolicyIsNamedOnceAndTheDefaultAddsNothing() throws {
        let plain = try Self.notes(.default)
        #expect(!plain.contains { $0.hasPrefix("policy") } && ProposerPolicy.default.noteLine == nil)
        let p = ProposerPolicy(currie: Currie(alpha: 0.005, beta: 0.2), pool: ["Al", "Mg"], excluded: ["Ne"],
                               thresholds: IdentificationThresholds(peakSigma: 4), rangeMarginFWHM: 1,
                               sumPeakToleranceKeV: 0.1, context: ElementContext(quantifyByDefault: ["Cu", "Fe"], implantedElements: []))
        let named = try Self.notes(p).filter { $0.hasPrefix("policy (non-default): ") }
        #expect(named.count == 1)
        #expect(named.first == "policy (non-default): currie = alpha 0.005 beta 0.2, pool = [Al, Mg], excluded = [Ne], "
                + "thresholds.peakSigma = 4.0, rangeMarginFWHM = 1.0, sumPeakToleranceKeV = 0.1, "
                + "context.quantifyByDefault = [Cu, Fe], context.implantedElements = []")
        // Each field class alone: a number, a Bool, a set, a list, a struct field; the unchanged ones stay out.
        #expect(ProposerPolicy(minimumLineEnergyKeV: 0.3).noteLine == "policy (non-default): minimumLineEnergyKeV = 0.3")
        #expect(ProposerPolicy(thresholds: IdentificationThresholds(maximumPeaks: 10)).noteLine == "policy (non-default): thresholds.maximumPeaks = 10.0")
        #expect(ProposerPolicy(thresholds: IdentificationThresholds(relativeModelTerm: 0.02)).noteLine == "policy (non-default): thresholds.relativeModelTerm = 0.02")
        #expect(ProposerPolicy(context: ElementContext(gridElements: ["Ni"])).noteLine == "policy (non-default): context.gridElements = [Ni]")
    }
}
