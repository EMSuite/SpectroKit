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

    /// A low loss with its zero-loss peak at 0 eV and a plasmon.
    private static func low() throws -> LowLossSpectrumImage {
        let counts = (0 ..< 2 * 120).map { (i: Int) -> Double in
            let energy = Double(i % 120) - 20
            return 1e5 * exp(-energy * energy / 2) + 5e3 * exp(-pow((energy - 22) / 6, 2))
        }
        return try LowLossSpectrumImage(nx: 2, ny: 1, channels: 120, counts: counts, energyOffsetEV: -20, energyScaleEV: 1)
    }

    /// Mutation: a field left out of the coding keys or read under another's key; `nil` amounts written as 0; a flag read back as false.
    @Test func aModelFitComesBackWithoutItsCurve() throws {
        let windows = [EdgeWindows(backgroundEV: 230 ... 279, signalEV: 284 ... 320), EdgeWindows(backgroundEV: 340 ... 396, signalEV: 401 ... 450)]
        let joint = try EELSModelFit.fit(coreLoss: Self.core(), edges: Self.edges, microscope: Self.microscope, mask: Self.mask)
        let windowed = try EELSModelFit.fit(coreLoss: Self.core(), edges: Self.edges, microscope: Self.microscope, mask: Self.mask,
                                            options: EELSModelOptions(stripPrecedingEdges: true), edgeWindows: windows)
        let convolved = try EELSModelFit.fit(coreLoss: Self.core(), edges: Self.edges, microscope: Self.microscope, lowLoss: Self.low(), mask: Self.mask)
        let bound = try EELSModelFit.fit(coreLoss: Self.core(), edges: Self.edges, microscope: Self.microscope, mask: Self.mask,
                                         options: EELSModelOptions(exponentRange: 0 ... 2))
        #expect(convolved.convolved && convolved.pixels[0][0].arealDensityPerNM2 != nil && bound.exponentAtBound == [true, false])
        for fit in [joint, windowed, convolved, bound] {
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
        let fit = try EELSMLLS.fit(coreLoss: Self.core(), edges: Self.edges, microscope: Self.microscope, lowLoss: Self.low(), mask: Self.mask,
                                   options: EELSMLLSOptions(startEnergyEV: 230, references: [slope]))
        #expect(fit.modelCurve(pixel: 0) != nil && fit.pixels[0].references.count == 1 && fit.convolved)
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
        let linear = try EELSMLLS.fit(coreLoss: Self.core(), edges: Self.edges, microscope: Self.microscope,
                                      options: EELSMLLSOptions(startEnergyEV: 230, references: [[Double](repeating: 1, count: 400)]))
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
        // One changed field of the first pixel: an amount or a reference shape too few, a number missing, a wrong count of degrees of freedom, a
        // reason beside an answer.
        let changes: [(String, Any?)] = [("intensities", [Any]()), ("references", [Any]()), ("background", nil), ("exponent", nil),
                                         ("residualSumOfSquares", nil), ("degreesOfFreedom", 7), ("unavailable", "masked")]
        for (key, value) in changes {
            #expect(throws: DecodingError.self, Comment(rawValue: key)) {
                try Self.stored(linear) { json in
                    var pixels = json["pixels"] as? [[String: Any]] ?? []
                    pixels[0][key] = value
                    json["pixels"] = pixels
                }
            }
        }
        for window in [[-5, 394], [0, Int.max], [Int.min, Int.max]] {
            #expect(throws: DecodingError.self, "\(window)") { try Self.stored(linear) { $0["windowChannels"] = window } }
        }
        #expect(throws: DecodingError.self) { try Self.stored(model) { $0["pixels"] = [[[String: Any](), [:]], [[:], [:]]] } }
        #expect(throws: DecodingError.self) { try Self.stored(model) { $0["shells"] = [[Any](), []] } }
        #expect(throws: DecodingError.self, "no edge at all, with every other list to match") {
            try Self.stored(linear) { json in
                json["edges"] = [Any](); json["shells"] = [Any]()
                json["pixels"] = (json["pixels"] as? [[String: Any]])?.map { $0.merging(["intensities": [Any](), "degreesOfFreedom": 368]) { $1 } }
            }
        }
    }

    // MARK: The form in a file

    /// `json` read and written again: the same object, so neither the names nor the numbers of a file kept today move.
    private static func keeps<T: Codable>(_ type: T.Type, _ json: String) throws -> T {
        let value = try JSONDecoder().decode(T.self, from: Data(json.utf8))
        let was = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary)
        #expect(written == was)
        return value
    }

    /// Files hold these names. A change here loses people's fits: a property added later is optional and joins no existing literal.
    /// Mutation: a stored property, a key or a raw value renamed.
    @Test func aModelFitKeepsItsFormInAFile() throws {
        let fit = try Self.keeps(EELSModelResult.self, """
        {"nx": 2, "ny": 1, "edges": [{"element": "C", "subshell": "K1", "onsetEV": 284}],
         "shells": [[{"element": "C", "subshell": "K1", "onsetEV": 284}]],
         "pixels": [[{"intensity": 0.5, "arealDensityPerNM2": 5, "intensityStd": 0.25}], [{"unavailable": "masked"}]],
         "backgrounds": [{"a": 64, "r": 2.5}, null], "exponentAtBound": [true, false], "residualSumOfSquares": [1.5, null],
         "windowEV": [230, 320], "preEdgeWindowEV": [230, 279], "convolved": true, "methodName": "m", "validation": "none",
         "edgeWindows": [{"backgroundEV": [230, 279], "signalEV": [284, 320]}], "fitRangeEV": [[284, 320]],
         "edgeBackgrounds": [[{"a": 64, "r": 2.5}], [null]], "strippedPrecedingEdges": true}
        """)
        #expect(fit.edges == [.carbonK] && fit.pixels[0][0].intensity == 0.5 && fit.pixels[1][0].unavailable == .masked)
        #expect(fit.pixels[0][0].arealDensityPerNM2 == 5 && fit.pixels[0][0].intensityStd == 0.25 && fit.exponentAtBound == [true, false])
        #expect(fit.windowEV == 230 ... 320 && fit.preEdgeWindowEV == 230 ... 279 && fit.convolved && fit.strippedPrecedingEdges)
        #expect(fit.backgrounds[0]?.a == 64 && fit.backgrounds[0]?.r == 2.5 && fit.edgeWindows?[0].signalEV == 284 ... 320)
    }

    /// The range the exponents were searched in was added later, so it has a literal of its own: files made since hold it under this name.
    /// Mutation: the property renamed.
    @Test func theExponentRangeKeepsItsNameInAFile() throws {
        let file = """
        {"nx": 1, "ny": 1, "edges": [{"element": "C", "subshell": "K1", "onsetEV": 284}],
         "shells": [[{"element": "C", "subshell": "K1", "onsetEV": 284}]],
         "pixels": [[{"intensity": 0.5, "intensityStd": 0.25}]], "backgrounds": [{"a": 64, "r": 5}], "exponentAtBound": [true],
         "residualSumOfSquares": [1.5], "windowEV": [230, 320], "preEdgeWindowEV": [230, 279], "convolved": false, "methodName": "m", "validation": "none",
         "edgeWindows": [{"backgroundEV": [230, 279], "signalEV": [284, 320]}], "fitRangeEV": [[284, 320]],
         "edgeBackgrounds": [[{"a": 64, "r": 5}]], "strippedPrecedingEdges": false, "exponentRange": [1.5, 5]}
        """
        let fit = try Self.keeps(EELSModelResult.self, file)
        #expect(fit.exponentRange == 1.5 ... 5 && fit.exponentAtBound(pixel: 0, edge: 0))
        // Without the range the pixel's flag can only be the one edge's.
        let older = try Self.keeps(EELSModelResult.self, file.replacingOccurrences(of: ", \"exponentRange\": [1.5, 5]", with: ""))
        #expect(older.exponentRange == nil && older.exponentAtBound(pixel: 0, edge: 0))
    }

    @Test func aLinearFitKeepsItsFormInAFile() throws {
        let fit = try Self.keeps(EELSMLLSResult.self, """
        {"nx": 1, "ny": 2, "edges": [{"element": "C", "subshell": "K1", "onsetEV": 284}],
         "shells": [[{"element": "C", "subshell": "K1", "onsetEV": 284}]],
         "pixels": [{"background": {"value": 64, "standardError": 2}, "exponent": 2.5, "intensities": [{"value": 0.5}],
                     "references": [{"value": 3, "standardError": 1}], "residualSumOfSquares": 1.5, "degreesOfFreedom": 88},
                    {"intensities": [], "references": [], "degreesOfFreedom": 0, "unavailable": "fitFailed"}],
         "windowEV": [230, 320], "windowChannels": [30, 120], "convolved": true, "methodName": "m", "validation": "none"}
        """)
        #expect(fit.pixels[0].background?.standardError == 2 && fit.pixels[0].exponent == 2.5 && fit.pixels[0].references[0].value == 3)
        #expect(fit.pixels[1].unavailable == .fitFailed && fit.windowChannels == 30 ... 120 && fit.convolved)
    }
}
