//
//  EELSCompositionTests.swift
//  Role: at% and wt% for every element the kit ships an edge of. Until December 2026 the masses were a list of eight elements, and one edge of any
//        other element took the composition of all of them away, with "no fitted edge" as the reason.
//

import Foundation
import Testing
import SpectroCore
@testable import SpectroEELS

struct EELSCompositionTests {

    /// YAlO3 (Y 20, Al 20, O 60 at%; Y 54.24, Al 16.46, O 29.29 wt%) planted from the kit's own cross sections on a power law, without noise:
    /// O K 532, Al K 1560, Y L3 2080 with L2 and L1. Both fits give it back.
    @Test func yttriumInYAlO3HasAComposition() throws {
        let microscope = EELSMicroscope(beamEnergyKeV: 200, convergenceMrad: 10, collectionMrad: 40)
        let edges = try [("O", "K1"), ("Al", "K1"), ("Y", "L3"), ("Y", "L2"), ("Y", "L1")].map { try #require(CoreLossEdge.bundled($0.0, $0.1)) }
        let atoms = ["O": 3.0, "Al": 1.0, "Y": 1.0]
        let offset = 400.0, scale = 1.0, channels = 2400
        let energies = (0 ..< channels).map { offset + scale * Double($0) }
        var counts = energies.map { 5e12 * pow($0, -3) * scale }
        for e in edges {
            let table = try #require(GOSTable.bundled(e))
            let section = try #require(EdgeCrossSection(table: table, beamEnergyKeV: 200, convergenceMrad: 10, collectionMrad: 40))
            for (c, s) in section.differential(energies).enumerated() { counts[c] += 50 * atoms[e.element]! * s * scale }
        }
        let core = try CoreLossSpectrumImage(nx: 1, ny: 1, channels: channels, counts: counts, energyOffsetEV: offset, energyScaleEV: scale)
        let symbols = ["O", "Al", "Y"], at = [60.0, 20, 20]
        let mass = [3 * 15.9994, 26.9815386, 88.90585], total = mass.reduce(0, +)

        let model = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: microscope)
        let mlls = try EELSMLLS.fit(coreLoss: core, edges: edges, microscope: microscope, options: EELSMLLSOptions(exponent: .perPixel([3])))
        for (name, pixel) in [("model", try EELSQuantification.composition(model, symbols: symbols)[0]),
                              ("MLLS", try EELSQuantification.composition(mlls, symbols: symbols)[0])] {
            try #require(pixel.unavailable == nil, Comment(rawValue: name))
            for i in 0 ..< 3 {
                #expect(abs(pixel.atomicPercent[i] - at[i]) < 1e-3, Comment(rawValue: "\(name) \(symbols[i]) \(pixel.atomicPercent[i]) at%"))
                #expect(abs(pixel.weightPercent[i] - 100 * mass[i] / total) < 1e-3, Comment(rawValue: "\(name) \(symbols[i]) \(pixel.weightPercent[i]) wt%"))
            }
        }
        // An element without an edge in the fit is still named as that.
        #expect(throws: EELSModelError.symbolNotFitted("Ti")) { try EELSQuantification.composition(model, symbols: ["O", "Ti"]) }
    }

    /// Every element with a bundled edge has a mass, so no edge the kit offers can take the composition away.
    @Test func everyBundledElementHasAMass() {
        let elements = Set(CoreLossEdge.bundled.map(\.element))
        #expect(elements.count > 80)
        #expect(elements.filter { EELSQuantification.atomicMasses[$0] == nil }.isEmpty)
        #expect(EELSQuantification.atomicMasses["Y"] == 88.90585 && EELSQuantification.atomicMasses["Fe"] == 55.845)
    }

    /// A missing mass is its own error, not "no fitted edge".
    @Test func aMissingMassIsNotAMissingEdge() throws {
        let edges = [CoreLossEdge.oxygenK, CoreLossEdge.ironL3]
        #expect(throws: EELSCompositionError.noAtomicMass("Fe")) { try EELSQuantification.columns(["O", "Fe"], edges: edges, masses: ["O": 16]) }
        #expect(throws: EELSModelError.symbolNotFitted("Fe")) { try EELSQuantification.columns(["O", "Fe"], edges: [.oxygenK], masses: ["O": 16]) }
        #expect(EELSCompositionError.noAtomicMass("Fe").errorDescription?.contains("Fe") == true)
    }
}
