//
//  EELSComposition.swift
//  Role: atomic and weight percent from a fitted EELS model (the macTEM design 2.3 ask). The amount of an element is its master edge's
//        intensity, which is proportional to the areal density with the same factor for every edge of one image (the low-loss dose, or the
//        implicit unit without a low loss), so ratios of intensities are ratios of atoms.
//

import Foundation
import SpectroCore

/// One pixel's composition, in the order of the `symbols` it was asked for. A pixel with no answer has empty arrays and a reason.
public struct EELSCompositionPixel: Sendable, Equatable {
    public let atomicPercent: [Double]
    public let weightPercent: [Double]
    public let unavailable: EELSUnavailable?
    /// Per symbol: true where the element's amount is at or below zero, so it is not detected and counts as 0 at% and 0 wt% (the others are
    /// normalised among themselves). Empty where the pixel has no answer.
    public let notDetected: [Bool]

    init(atomicPercent: [Double], weightPercent: [Double], unavailable: EELSUnavailable?, notDetected: [Bool] = []) {
        self.atomicPercent = atomicPercent; self.weightPercent = weightPercent; self.unavailable = unavailable; self.notDetected = notDetected
    }
}

/// Why a composition was refused for a reason other than the fit (`EELSModelError` holds those). A type of its own, so a consumer's exhaustive
/// switch over `EELSModelError` stays complete.
public nonisolated enum EELSCompositionError: LocalizedError, Equatable, Sendable {
    /// The element has a fitted edge, but the kit has no atomic mass for it, so there is no wt%.
    case noAtomicMass(String)

    public var errorDescription: String? {
        switch self {
        case .noAtomicMass(let s): "No atomic mass is known for \(s), so at% and wt% cannot be given."
        }
    }
}

public enum EELSQuantification {
    /// Atomic weights (g/mol) of Z = 1...95, exSpy's table, the one the EDS quantification uses: every element with a bundled edge is in it.
    public static let atomicMasses: [String: Double] = QuantElementData.bySymbol.mapValues(\.atomicWeight)

    /// Per symbol, the position of its first edge in `edges` and its atomic mass. Throws `symbolNotFitted` for a symbol with no edge there (or listed
    /// twice) and `EELSCompositionError.noAtomicMass` for a fitted one without a mass.
    static func columns(_ symbols: [String], edges: [CoreLossEdge], masses table: [String: Double] = atomicMasses) throws -> (columns: [Int], masses: [Double]) {
        if let dup = symbols.enumerated().first(where: { i, s in symbols[..<i].contains(s) })?.element { throw EELSModelError.symbolNotFitted(dup + " (listed twice)") }
        var columns: [Int] = [], masses: [Double] = []
        for s in symbols {
            guard let g = edges.firstIndex(where: { $0.element == s }) else { throw EELSModelError.symbolNotFitted(s) }
            guard let m = table[s] else { throw EELSCompositionError.noAtomicMass(s) }
            columns.append(g); masses.append(m)
        }
        return (columns, masses)
    }

    /// at% and wt% of `symbols` at every pixel of `result` (a one-pixel result from a summed region works the same). An element with several
    /// independent edges (K and L) uses the first in fit order. A pixel is unavailable when an edge failed (its reason is kept), the amounts do
    /// not sum to a positive number (`noComposition`), or an amount is negative. Throws `symbolNotFitted` for a symbol with no edge in the model.
    /// There is no uncertainty on the percentages (open item).
    public static func composition(_ result: EELSModelResult, symbols: [String]) throws -> [EELSCompositionPixel] {
        let (columns, masses) = try Self.columns(symbols, edges: result.edges)
        return result.pixels.map { pixel in
            var amounts: [Double] = []
            for g in columns {
                guard let v = pixel[g].intensity else {
                    return EELSCompositionPixel(atomicPercent: [], weightPercent: [], unavailable: pixel[g].unavailable ?? .fitFailed)
                }
                amounts.append(v)
            }
            let atoms = amounts.reduce(0, +)
            let weights = zip(amounts, masses).map { $0 * $1 }.reduce(0, +)
            guard atoms > 0, weights > 0, amounts.allSatisfy({ $0 >= 0 }) else {
                return EELSCompositionPixel(atomicPercent: [], weightPercent: [], unavailable: .noComposition)
            }
            return EELSCompositionPixel(atomicPercent: amounts.map { 100 * $0 / atoms },
                                        weightPercent: zip(amounts, masses).map { 100 * $0 * $1 / weights }, unavailable: nil,
                                        notDetected: amounts.map { $0 <= 0 })
        }
    }
}
