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
        // The default range, as for the empirical continuum (#156): the axis runs to 20.47 keV, the fit stops at 20.
        #expect(plain.fitRange.source == .defaultLimit && plain.fitRange.toKeV == 20)
        #expect(plain.footerLines.contains { $0.hasPrefix("fit range 0.2\u{2013}20 keV (default; axis to 20.47 keV)") }, "\(plain.footerLines)")
        // The unlisted-line check proposes on the empirical continuum it was validated with, not on the polynomial.
        if case .continuum(let form) = UnlistedLineChecker.proposerSettings(plain).background { #expect(form.edges == [1.5596]) } else {
            Issue.record("the unlisted-line check's proposer runs on \(UnlistedLineChecker.proposerSettings(plain).background)")
        }

        let named = try Self.run(.wholeRangePolynomial6)
        #expect(plain.fit.values == named.fit.values)
        #expect(plain.method.hash == named.method.hash)

        let alEdge = try Self.run(.empiricalWithAlEdge)
        #expect(alEdge.fit.backgroundLabel.contains("split at 1.5596 keV"), "\(alEdge.fit.backgroundLabel)")
        if case .continuum(let form) = alEdge.fitSettings.background { #expect(form.edges == [1.5596]) } else {
            Issue.record("the chosen empirical background is \(alEdge.fitSettings.background), not the continuum")
        }
    }

    /// The default fit's net areas against exSpy's own: a planted spectrum without Al (Si, Ti, Fe and Cu K and L lines with the kit's
    /// shapes, which equal exSpy's, on a smooth continuum with no edge, counts rounded), escape and sum peaks off (eXSpy fits neither),
    /// the default range 0.2-20 keV (channels 20...2000). Reference: exSpy 0.3.2 `create_model()` (its sixth-order polynomial) on the
    /// same counts cropped to channels 20...2000, `fit(optimizer="lstsq")`, a Python run for #159. Tolerance rtol 1e-4: the planted
    /// counts are rounded on each side from line shapes that agree to 1e-9 (SpectroscopyFitTests `testDesignColumnsMatchHyperspy`),
    /// which can move a count; the FePt parity row holds 2e-4. The planted areas themselves are read 0.4 % (Ti K-alpha) to 11.7 %
    /// (Fe L-alpha) off by both: that is the polynomial's misfit of this continuum, not a kit error.
    /// Mutations: the default background back to the Al-edge continuum; the polynomial given the whole axis - red.
    @Test func testTheDefaultFitEqualsExSpysOnAPlantedSpectrumWithoutAl() throws {
        let axis = Self.axis
        let energies = (0..<axis.size).map { axis.energy(ofChannel: $0) }
        let planted: [String: Double] = ["Si_Ka": 300_000, "Ti_Ka": 250_000, "Ti_La": 20_000, "Fe_Ka": 200_000, "Fe_La": 30_000,
                                         "Cu_Ka": 350_000, "Cu_La": 60_000]
        var mu = energies.map { $0 < 0.2 ? 0 : 6000 * exp(-$0 / 5) * (1 - exp(-$0 / 0.4)) }
        let model = EDSLineModel.build(elements: ["Si", "Ti", "Fe", "Cu"], axis: axis, beamEnergy: 200, resolutionMnKaEV: 130, escapePeaks: false)
        for g in model.groups { if let area = planted[g.id] {
            let col = EDSLineModel.column(of: g.lines, energies: energies, scale: axis.scale)
            for i in mu.indices { mu[i] += area * col[i] }
        } }
        #expect(Set(model.groups.map(\.id)) == Set(planted.keys), "\(model.groups.map(\.id))")
        var m = QuantificationMethod()
        m.elements = ["Si", "Ti", "Fe", "Cu"].map { .init(symbol: $0, role: .quantify, isManual: false) }
        m.beamEnergyKeV = 200; m.absorptionCorrection = false; m.lockEnergyAxis = true
        let meta = SpectrumImageMetadata(fileName: "planted", filePath: "", scanWidth: 1, scanHeight: 1, channelCount: axis.size,
                                         energyOffsetEV: 0, energyDispersionEV: 10)
        let input = PooledQuantificationInput(counts: mu.map { UInt64($0.rounded()) }, axis: axis, method: m, metadata: meta,
                                              regionName: "planted", pixelCount: 1,
                                              policy: QuantificationPolicy(fit: FitPolicy(escapePeaks: false, sumPeaks: .off)))
        let q = try PooledQuantifier.run(input, tables: nil)
        #expect(q.fit.channels == 20..<2001)
        let exspy: [String: Double] = ["Si_Ka": 301_736.946, "Ti_Ka": 248_894.086, "Ti_La": 18_935.277, "Fe_Ka": 202_119.801,
                                       "Fe_La": 33_500.672, "Cu_Ka": 351_629.995, "Cu_La": 64_696.838]
        for (id, ref) in exspy.sorted(by: { $0.key < $1.key }) {
            let v = try #require(zip(q.fit.groupIDs, q.fit.values).first { $0.0 == id }?.1, "\(id) in \(q.fit.groupIDs)")
            print(String(format: "DEFAULT-VS-EXSPY %@ kit %.3f exSpy %.3f rel %.2e", id, v, ref, v / ref - 1))
            #expect(abs(v / ref - 1) <= 1e-4, "\(id): kit \(v), exSpy \(ref)")
        }
    }
}
