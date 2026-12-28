//
//  StoredFitTests.swift
//  Role: a finished EELS fit written as JSON and read back: every value the app shows is there, the curve is not, and a result whose lists do
//        not fit its image is refused. The two fits' own numbers are tested in EELSModelFitTests, EdgeWindowsTests and EELSMLLSTests.
//

import Foundation
import Testing
import SpectroCore
import SpectroEELS

struct StoredFitTests {

    private static let microscope = EELSMicroscope(beamEnergyKeV: 200, convergenceMrad: 10, collectionMrad: 20)
    private static let edges: [CoreLossEdge] = [.carbonK, .nitrogenK]
    private static let mask = [true, false]

    /// Two pixels of a power law with counting-like wiggles, the second masked out.
    private static func core() throws -> CoreLossSpectrumImage {
        let counts = (0 ..< 2 * 400).map { (i: Int) -> Double in
            let background = 5e9 * pow(200 + Double(i % 400), -2.7)
            return background * (1 + 0.01 * sin(Double(i)))
        }
        return try CoreLossSpectrumImage(nx: 2, ny: 1, channels: 400, counts: counts, energyOffsetEV: 200, energyScaleEV: 1)
    }

    /// The JSON written, `edit` applied to it, and the value read back.
    private static func stored<T: Codable>(_ value: T, edit: (inout [String: Any]) -> Void = { _ in }) throws -> T {
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        edit(&json)
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// Mutation: a field left out of the coding keys or read under another's key; `nil` amounts written as 0.
    @Test func aModelFitComesBackWithoutItsCurve() throws {
        let windows = [EdgeWindows(backgroundEV: 230 ... 279, signalEV: 284 ... 320), EdgeWindows(backgroundEV: 340 ... 396, signalEV: 401 ... 450)]
        let joint = try EELSModelFit.fit(coreLoss: Self.core(), edges: Self.edges, microscope: Self.microscope, mask: Self.mask)
        let windowed = try EELSModelFit.fit(coreLoss: Self.core(), edges: Self.edges, microscope: Self.microscope, mask: Self.mask,
                                            options: EELSModelOptions(stripPrecedingEdges: true), edgeWindows: windows)
        for fit in [joint, windowed] {
            #expect(fit.modelCurve(pixel: 0) != nil)
            let back = try Self.stored(fit)
            #expect(back.nx == 2 && back.ny == 1 && back.edges == fit.edges && back.shells == fit.shells && back.pixels == fit.pixels)
            #expect(back.pixels[1].allSatisfy { $0.unavailable == .masked && $0.intensity == nil })
            #expect(back.backgrounds == fit.backgrounds && back.exponentAtBound == fit.exponentAtBound)
            #expect(back.residualSumOfSquares == fit.residualSumOfSquares)
            #expect(back.windowEV == fit.windowEV && back.preEdgeWindowEV == fit.preEdgeWindowEV && back.convolved == fit.convolved)
            #expect(back.methodName == fit.methodName && back.validation == fit.validation && back.quantifyText(pixel: 0) == fit.quantifyText(pixel: 0))
            #expect(back.edgeWindows == fit.edgeWindows && back.fitRangeEV == fit.fitRangeEV && back.edgeBackgrounds == fit.edgeBackgrounds)
            #expect(back.strippedPrecedingEdges == fit.strippedPrecedingEdges && back.exponent(pixel: 0, edge: 1) == fit.exponent(pixel: 0, edge: 1))
            #expect(back.modelCurve(pixel: 0) == nil)
        }
        #expect(windowed.edgeWindows == windows && windowed.strippedPrecedingEdges)
    }

    @Test func aLinearFitComesBackWithoutItsCurve() throws {
        let slope = (0 ..< 400).map { 1 + Double($0) / 400 }
        let fit = try EELSMLLS.fit(coreLoss: Self.core(), edges: Self.edges, microscope: Self.microscope, mask: Self.mask,
                                   options: EELSMLLSOptions(startEnergyEV: 230, references: [slope]))
        #expect(fit.modelCurve(pixel: 0) != nil && fit.pixels[0].references.count == 1)
        let back = try Self.stored(fit)
        #expect(back.nx == 2 && back.ny == 1 && back.edges == fit.edges && back.shells == fit.shells && back.pixels == fit.pixels)
        #expect(back.windowEV == fit.windowEV && back.windowChannels == fit.windowChannels && back.convolved == fit.convolved)
        #expect(back.methodName == fit.methodName && back.validation == fit.validation)
        #expect(back.modelCurve(pixel: 0) == nil)
    }

    /// A caller indexes the lists by pixel and by edge, so a damaged file must fail here and not there.
    /// Mutation: any one of the checks in `init(from:)` removed.
    @Test func aResultThatDoesNotFitItsImageIsRefused() throws {
        let windows = [EdgeWindows(backgroundEV: 230 ... 279, signalEV: 284 ... 320), EdgeWindows(backgroundEV: 340 ... 396, signalEV: 401 ... 450)]
        let model = try EELSModelFit.fit(coreLoss: Self.core(), edges: Self.edges, microscope: Self.microscope, edgeWindows: windows)
        let linear = try EELSMLLS.fit(coreLoss: Self.core(), edges: Self.edges, microscope: Self.microscope, options: EELSMLLSOptions(startEnergyEV: 230))
        func dropLast(_ key: String) -> (inout [String: Any]) -> Void { { $0[key] = ($0[key] as? [Any])?.dropLast().map { $0 } } }
        func dropInner(_ key: String) -> (inout [String: Any]) -> Void { { $0[key] = ($0[key] as? [[Any]])?.map { Array($0.dropLast()) } } }
        for size in [3, 0, -2, Int.max] {
            #expect(throws: DecodingError.self) { try Self.stored(model) { $0["nx"] = size } }
            #expect(throws: DecodingError.self) { try Self.stored(linear) { $0["nx"] = size } }
        }
        for key in ["pixels", "shells", "backgrounds", "exponentAtBound", "residualSumOfSquares", "edgeWindows", "fitRangeEV", "edgeBackgrounds"] {
            #expect(throws: DecodingError.self, Comment(rawValue: key)) { try Self.stored(model, edit: dropLast(key)) }
        }
        for key in ["pixels", "edgeBackgrounds"] {
            #expect(throws: DecodingError.self, Comment(rawValue: key)) { try Self.stored(model, edit: dropInner(key)) }
        }
        for key in ["pixels", "shells"] {
            #expect(throws: DecodingError.self, Comment(rawValue: key)) { try Self.stored(linear, edit: dropLast(key)) }
        }
        #expect(throws: DecodingError.self) {
            try Self.stored(linear) { json in
                json["pixels"] = (json["pixels"] as? [[String: Any]])?.map { pixel in pixel.merging(["intensities": [Any]()]) { _, new in new } }
            }
        }
    }
}
