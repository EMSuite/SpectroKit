//
//  TypedDensityTests.swift
//  Role: the typed density of the Cliff-Lorimer absorption correction (SpectroKit#62). The fixture (tools/edx-density/pins.py) plants the lines of five
//        oxides and a nitride of known density in a flat film and holds exSpy's own quantification of them, as its users call it and with its mass
//        thickness replaced by density x thickness.
//

import Foundation
import Testing
import SpectroCore
import SpectroTestSupport
import SpectroEDX

struct TypedDensityTests {

    private struct Fixture: Decodable {
        struct Case: Decodable {
            let material: String; let elements: [String]; let lines: [String]; let kFactors: [Double]
            let densityGPerCm3: Double; let thicknessNm: Double; let takeOffDegrees: Double
            let atomicPercentTruth: [Double]; let intensities: [Double]
            let exspyDefault: [Double]; let exspyDefaultMassThickness: Double; let exspyConverged: [Double]
            let typed: [Double]; let typedMassThickness: Double
        }
        let cases: [Case]
    }

    private static let cases: [Fixture.Case] = {
        let url = FixtureDirs.fixtures(of: "SpectroEDXTests").appendingPathComponent("edx-density-exspy.json")
        return try! JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).cases
    }()

    private static func setup(_ c: Fixture.Case, density: Double? = nil, tight: Bool) -> EDXQuantificationSetup {
        let energies = c.lines.map { XRayLines.line($0)!.energy }
        return EDXQuantificationSetup(
            elements: c.elements, method: .cliffLorimer(kFactors: c.kFactors, thicknessNm: c.thicknessNm),
            absorption: EDXAbsorptionSetting(takeOffDegrees: c.takeOffDegrees, lineEnergiesKeV: energies, convergencePercent: tight ? 1e-8 : 0.5,
                                             maxIterations: tight ? 200 : 30, exspySignedCriterion: true),
            densityGPerCm3: density)
    }

    /// Without a density the numbers are exSpy's, at its default convergence and converged (atol 1e-3 on percent, exSpy's own test tolerance).
    /// With one they are exSpy's with that mass thickness, and the planted composition comes back.
    @Test func bothDensitiesMatchExspy() throws {
        #expect(Self.cases.count == 18)
        for c in Self.cases {
            let name = "\(c.material) \(c.thicknessNm) nm"
            func check(_ got: EDXQuantificationPixel, _ want: [Double], _ mass: Double?, _ what: String) {
                for (g, w) in zip(got.atomicPercent, want) { #expect(abs(g - w) < 1e-3, Comment(rawValue: "\(name) \(what): \(g) vs \(w)")) }
                if let mass { #expect(relativeDifference(got.massThickness ?? 0, mass) < 1e-6, Comment(rawValue: "\(name) \(what)")) }
            }
            check(try EDXQuantification.quantify(intensities: c.intensities, setup: Self.setup(c, tight: false)), c.exspyDefault, c.exspyDefaultMassThickness, "exSpy default")
            check(try EDXQuantification.quantify(intensities: c.intensities, setup: Self.setup(c, tight: true)), c.exspyConverged, nil, "exSpy converged")
            let typed = try EDXQuantification.quantify(intensities: c.intensities, setup: Self.setup(c, density: c.densityGPerCm3, tight: true))
            check(typed, c.typed, c.typedMassThickness, "typed density")
            check(typed, c.atomicPercentTruth, nil, "truth")
        }
    }

    /// How far exSpy's mean density leaves an oxide from its composition: 1.8 at% on MgO, 8.3 at% on the O of SrTiO3, at 100 nm.
    @Test func theElementMeanUnderCorrectsAnOxide() throws {
        for (material, element, least) in [("MgO", "O", 1.7), ("SrTiO3", "O", 8.0), ("Si3N4", "N", 5.0)] {
            let c = try #require(Self.cases.first { $0.material == material && $0.thicknessNm == 100 })
            let i = try #require(c.elements.firstIndex(of: element))
            let rule = try EDXQuantification.quantify(intensities: c.intensities, setup: Self.setup(c, tight: true))
            #expect(c.atomicPercentTruth[i] - rule.atomicPercent[i] > least, Comment(rawValue: "\(material): \(rule.atomicPercent[i])"))
        }
    }

    /// The density goes with a thickness and Cliff-Lorimer, in the maps and the sigma too, and also sets the mass thickness when nothing is corrected.
    @Test func theDensityIsCheckedAndReachesEveryRoute() throws {
        let c = try #require(Self.cases.first { $0.material == "MgO" && $0.thicknessNm == 100 })
        let good = Self.setup(c, density: 3.58, tight: true)
        let one = try EDXQuantification.quantify(intensities: c.intensities, setup: good)
        let maps = try EDXQuantification.quantifyMaps(intensityMaps: c.intensities.map { [$0, $0] }, rows: 1, columns: 2, setup: good)
        #expect(maps.atomicPercent.map { $0[1] } == one.atomicPercent)
        #expect(try EDXQuantification.quantifyWithSigma(intensities: c.intensities, thicknessSigmaNm: 10, setup: good).pixel == one)

        var thin = good; thin.absorption = nil
        let uncorrected = try EDXQuantification.quantify(intensities: c.intensities, setup: thin)
        #expect(relativeDifference(try #require(uncorrected.massThickness), 3.58e-4) < 1e-12)

        for bad in [0, -1, Double.nan, .infinity] {
            var s = good; s.densityGPerCm3 = bad
            #expect(throws: QuantError.self) { try EDXQuantification.quantify(intensities: c.intensities, setup: s) }
        }
        var noThickness = thin; noThickness.method = .cliffLorimer(kFactors: c.kFactors, thicknessNm: nil)
        #expect(throws: QuantError.self) { try EDXQuantification.quantify(intensities: c.intensities, setup: noThickness) }
        let zeta = EDXQuantificationSetup(elements: c.elements, method: .zeta(zetaFactors: [100, 200]), beamCurrentNA: 1, liveTimeSeconds: 1, densityGPerCm3: 3.58)
        #expect(throws: QuantError.self) { try EDXQuantification.quantify(intensities: c.intensities, setup: zeta) }
    }

    /// The method record: a typed density changes the hash, no density leaves every older method's bytes as they were.
    @Test func theMethodRecordsATypedDensity() {
        var m = QuantificationMethod()
        #expect(!m.canonicalJSON.contains("densityGPerCm3"))
        let before = m.hash
        m.densityGPerCm3 = 3.58
        #expect(m.hash != before && QuantificationMethod.decode(m.canonicalJSON) == m)
    }
}
