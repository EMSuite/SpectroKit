import Foundation
import Testing
import SpectroCore
import SpectroEDX

/// SpectroKit#156: the default EDX background is eXSpy's (a whole-range polynomial, no absorption edge), not the empirical
/// continuum split at the Al K edge, which was tuned on Al alloys and put a free step at 1.5596 keV into every specimen's fit.
/// The empirical continuum stays an explicit choice. Each test names the mutation it catches.
@MainActor
struct DefaultBackgroundTests {

    /// Mutation: `background` defaulting to `.empiricalWithAlEdge` again - red.
    @Test func testTheDefaultBackgroundIsExSpysPolynomial() {
        let m = QuantificationMethod()
        #expect(m.background == .wholeRangePolynomial6)
        #expect(m.polynomialOrder == nil, "nil is order 6, eXSpy's")
        #expect(m.canonicalJSON.contains("\"background\":\"wholeRangePolynomial6\""), "\(m.canonicalJSON)")
    }

    /// A method stored under the old default names its background, so it decodes to it and replays as it ran; a JSON without
    /// the key was never readable and is still refused (no stored method silently changes its background).
    /// Mutation: a custom decoder that reads a missing or old key as the new default - red.
    @Test func testAStoredMethodKeepsItsBackground() throws {
        let old = #"{"absorptionCorrection":true,"background":"empiricalWithAlEdge","elements":[],"estimator":"leastSquares","kDate":"","kFactorSource":"computed","kSource":"","sigmaK":0.2,"typedK":[],"version":1}"#
        let m = try #require(QuantificationMethod.decode(old))
        #expect(m.background == .empiricalWithAlEdge)
        #expect(m.canonicalJSON == old, "the stored bytes, and so the replay hash, are unchanged")
        let noKey = #"{"absorptionCorrection":true,"elements":[],"estimator":"leastSquares","kDate":"","kFactorSource":"computed","kSource":"","sigmaK":0.2,"typedK":[],"version":1}"#
        #expect(QuantificationMethod.decode(noKey) == nil)
    }

    // MARK: - A spectrum with no Al

    private static let axis = EnergyAxis(offset: 0, scale: 0.01, size: 2048)   // to 20.48 keV

    /// A noiseless synthetic spectrum with no Al: Si, Ti, Fe and Cu K-alpha Gaussians on a smooth continuum with no edge.
    private static func counts() -> [UInt64] {
        let peaks: [(Double, Double)] = [(1.7399, 3000), (4.5108, 2500), (6.4038, 2000), (8.0478, 3500)]
        return (0..<axis.size).map { i in
            let e = axis.energy(ofChannel: i)
            var v = e < 0.2 ? 0 : 60 * exp(-e / 5) * (1 - exp(-e / 0.4))
            for (c, a) in peaks { let s = (0.06 + 0.0025 * c) / 2.355; v += a * exp(-0.5 * pow((e - c) / s, 2)) }
            return UInt64(v.rounded())
        }
    }

    private static func run(_ background: QuantificationMethod.Background?) throws -> PooledQuantification {
        var m = QuantificationMethod()
        if let background { m.background = background }
        m.elements = ["Si", "Ti", "Fe", "Cu"].map { .init(symbol: $0, role: .quantify, isManual: false) }
        m.beamEnergyKeV = 200; m.absorptionCorrection = false; m.lockEnergyAxis = true
        let meta = SpectrumImageMetadata(fileName: "planted", filePath: "", scanWidth: 1, scanHeight: 1, channelCount: axis.size,
                                         energyOffsetEV: 0, energyDispersionEV: 10)
        let input = PooledQuantificationInput(counts: counts(), axis: axis, method: m, metadata: meta, regionName: "planted", pixelCount: 1)
        return try PooledQuantifier.run(input, tables: QuantificationTables.bundled())
    }

    /// The default fit of a spectrum without Al has no edge step at 1.5596 keV: its background is the polynomial over the whole
    /// range (eXSpy's), and it is the same fit as the polynomial chosen by name. The Al-edge continuum, chosen, still splits there.
    /// Mutations: the default back to `.empiricalWithAlEdge` (the label and the settings show the split) - red; the polynomial
    /// case of `PooledQuantifier.run` given a continuum - red.
    @Test func testTheDefaultFitOfANonAlSpectrumHasNoAlEdgeStep() throws {
        let plain = try Self.run(nil)
        #expect(plain.fit.backgroundLabel.hasPrefix("background: polynomial order 6"), "\(plain.fit.backgroundLabel)")
        #expect(!plain.fit.backgroundLabel.contains("1.5596"))
        if case .polynomial(let order) = plain.fitSettings.background { #expect(order == 6) } else {
            Issue.record("the default fit's background is \(plain.fitSettings.background), not the polynomial")
        }
        #expect(plain.footerLines.contains { $0.contains("whole range, eXSpy parity") }, "\(plain.footerLines)")

        let named = try Self.run(.wholeRangePolynomial6)
        #expect(plain.fit.values == named.fit.values)
        #expect(plain.method.hash == named.method.hash)

        let alEdge = try Self.run(.empiricalWithAlEdge)
        #expect(alEdge.fit.backgroundLabel.contains("split at 1.5596 keV"), "\(alEdge.fit.backgroundLabel)")
        if case .continuum(let form) = alEdge.fitSettings.background { #expect(form.edges == [1.5596]) } else {
            Issue.record("the chosen empirical background is \(alEdge.fitSettings.background), not the continuum")
        }
    }
}
