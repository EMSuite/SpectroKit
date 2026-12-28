//
//  StoredMapsTests.swift
//  Role: finished composition maps written and read back, a failed pixel's NaN and reason with them, and maps that do not fit their image refused.
//

import Foundation
import Testing
import SpectroEDX

struct StoredMapsTests {

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan"); return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder(); d.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan"); return d
    }()

    /// Three pixels: quantified, without a count (fails), masked out.
    private static func maps(_ method: EDXQuantificationMethod, absorption: EDXAbsorptionSetting? = nil) throws -> EDXQuantificationMaps {
        let setup = EDXQuantificationSetup(elements: ["Al", "Zn"], method: method, absorption: absorption, beamCurrentNA: 0.5, liveTimeSeconds: 2)
        return try EDXQuantification.quantifyMaps(intensityMaps: [[300, 0, 200], [500, 0, 100]], rows: 1, columns: 3, setup: setup,
                                                  navigationMask: [false, false, true])
    }

    /// Every number of the maps, by its bits, so that a failed pixel's NaN compares too.
    private static func bits(_ m: EDXQuantificationMaps) -> [[UInt64]] {
        var lists: [[Double]] = m.weightPercent
        lists += m.atomicPercent
        lists += m.atoms ?? []
        lists.append(m.massThickness ?? [])
        return lists.map { list in list.map { $0.isNaN ? UInt64.max : $0.bitPattern } }
    }

    /// Mutation: a field read under another's key, or left out.
    @Test func finishedMapsComeBack() throws {
        let absorption = EDXAbsorptionSetting(takeOffDegrees: 22, lineEnergiesKeV: [1.4865, 8.6389])
        let all: [EDXQuantificationMaps] = [
            try Self.maps(.cliffLorimer(kFactors: [1, 1.9], thicknessNm: nil)),
            try Self.maps(.cliffLorimer(kFactors: [1, 1.9], thicknessNm: 80), absorption: absorption),
            try Self.maps(.crossSection(sectionsBarn: [30, 40], probeAreaNm2: 1)),
        ]
        #expect(all.map { $0.massThickness == nil } == [true, false, false] && all.map { $0.atoms == nil } == [true, true, false])
        for maps in all {
            #expect(maps.failures[0] == nil && maps.failures[1] != nil && maps.weightPercent[0][1].isNaN)
            let back = try Self.decoder.decode(EDXQuantificationMaps.self, from: Self.encoder.encode(maps))
            #expect(back.elements == maps.elements && back.rows == 1 && back.columns == 3 && back.iterations == maps.iterations)
            #expect(back.failures == maps.failures && back.validation == maps.validation)
            #expect((back.massThickness == nil) == (maps.massThickness == nil) && (back.atoms == nil) == (maps.atoms == nil))
            #expect(Self.bits(back) == Self.bits(maps))
        }
    }

    /// Mutation: any one of the checks in `init(from:)` removed.
    @Test func mapsThatDoNotFitTheirImageAreRefused() throws {
        let good = try Self.maps(.crossSection(sectionsBarn: [30, 40], probeAreaNm2: 1))
        typealias Edit = (inout EDXQuantificationMaps) -> Void
        var edits: [String: Edit] = [:]
        edits["rows"] = { $0.rows = 2 }
        edits["no rows"] = { $0.rows = 0 }
        edits["both negative"] = { $0.rows = -1; $0.columns = -3 }
        edits["overflow"] = { $0.rows = .max }
        edits["elements"] = { $0.elements = ["Al"] }
        edits["no elements"] = { $0.elements = []; $0.weightPercent = []; $0.atomicPercent = []; $0.atoms = [] }
        edits["weight"] = { $0.weightPercent[1] = [] }
        edits["atomic"] = { $0.atomicPercent.removeLast() }
        edits["mass"] = { $0.massThickness = [1] }
        edits["atoms"] = { $0.atoms?[0].removeLast() }
        edits["iterations"] = { $0.iterations = [] }
        edits["failures"] = { $0.failures = [] }
        for (name, edit) in edits {
            var maps = good
            edit(&maps)
            let data = try Self.encoder.encode(maps)
            #expect(throws: DecodingError.self, Comment(rawValue: name)) { try Self.decoder.decode(EDXQuantificationMaps.self, from: data) }
        }
    }

    /// Files hold these names. A change here loses people's maps: a property added later is optional and joins no existing literal.
    /// Mutation: a stored property renamed.
    @Test func mapsKeepTheirFormInAFile() throws {
        let json = Data("""
        {"elements": ["Al", "Zn"], "rows": 1, "columns": 2, "weightPercent": [[25, "nan"], [75, "nan"]], "atomicPercent": [[40, "nan"], [60, "nan"]],
         "massThickness": [2.5, "nan"], "atoms": [[16, "nan"], [20, "nan"]], "iterations": [3, 0], "failures": [null, "No counts."], "validation": "none"}
        """.utf8)
        let maps = try Self.decoder.decode(EDXQuantificationMaps.self, from: json)
        #expect(maps.elements == ["Al", "Zn"] && maps.weightPercent[1][0] == 75 && maps.atomicPercent[0][0] == 40 && maps.massThickness?[0] == 2.5)
        #expect(maps.atoms?[1][0] == 20 && maps.iterations == [3, 0] && maps.failures == [nil, "No counts."] && maps.weightPercent[0][1].isNaN)
        let was = try #require(try JSONSerialization.jsonObject(with: json) as? NSDictionary)
        let written = try #require(try JSONSerialization.jsonObject(with: Self.encoder.encode(maps)) as? NSDictionary)
        #expect(written == was)
    }
}
