import Foundation
import Testing
import SpectroTestSupport
import SpectroCore
import SpectroEDX

/// WP3c, "the default fit range, not the continuum".
/// The default upper fit limit is min(axis end, beam, 20 keV), decided on the file's axis; a typed limit is Expert
/// (`QuantificationMethod.fitToKeV`, nil = default, absent from the JSON); the at% row falls back from an unsupported K-alpha
/// to the highest supported group, named; a range-sensitivity statement (one fit to the axis end, not a sigma term) runs
/// with the unlisted-line check when the axis runs past the default.
/// Fixture: `Fixtures/eds-realistic-l-sim.json` (generator `tools/edx-sim/realistic_l_sim.py`, 80 keV axis, Ti planted 3000,
/// `plantSn` for P6); lines added with the app's own shapes, Poisson counts from SplitMix64 per seed (platform independent).
/// The pinned numbers were measured by the lane's harness on the pristine and the new Core (lane C report, logs P1-P6).
@MainActor
struct SpectroscopyFitRangeTests {

    private typealias Q = SpectroscopyQuantifyTests

    // MARK: The synthetic pool

    private struct SplitMix64: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func uniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
    }

    /// PTRS above 10, inversion below (as SpectroscopyUnlistedLineTests).
    private static func poisson(_ lam: Double, _ rng: inout SplitMix64) -> UInt64 {
        if lam <= 0 { return 0 }
        if lam < 10 {
            let l = exp(-lam); var k = 0.0; var p = 1.0
            repeat { k += 1; p *= rng.uniform() } while p > l
            return UInt64(k - 1)
        }
        let slam = lam.squareRoot(), loglam = log(lam)
        let b = 0.931 + 2.53 * slam, a = -0.059 + 0.02483 * b
        let invalpha = 1.1239 + 1.1328 / (b - 3.4), vr = 0.9277 - 3.6224 / (b - 2)
        while true {
            let u = rng.uniform() - 0.5, v = rng.uniform()
            let us = 0.5 - abs(u)
            let k = ((2 * a / us + b) * u + lam + 0.43).rounded(.down)
            if us >= 0.07 && v <= vr { return UInt64(k) }
            if k < 0 || (us < 0.013 && v > us) { continue }
            if log(v) + log(invalpha) - log(a / (us * us) + b) <= -lam + k * loglam - lgamma(k + 1) { return UInt64(k) }
        }
    }

    private struct Fixture: Decodable {
        let offset: Double, scale: Double, size: Int, beam: Double, fwhmMnKa: Double
        let continuum: [Double]; let areas: [String: Double]; let planted: [String]
        let listedFour: [String]; let listedSeven: [String]; let seeds: [UInt64]
        let plantSn: [String: Double]
        var axis: EnergyAxis { EnergyAxis(offset: offset, scale: scale, size: size) }
    }

    private static let fx: Fixture = try! JSONDecoder().decode(
        Fixture.self, from: Data(contentsOf: EDXFixtures.dir.appendingPathComponent("eds-realistic-l-sim.json")))

    private static func counts(seed: UInt64, sn: Bool = false) -> [UInt64] {
        let axis = fx.axis
        var mu = fx.continuum, areas = fx.areas, els = fx.planted
        if sn { areas.merge(fx.plantSn) { $1 }; els.append("Sn") }
        let energies = (0..<axis.size).map { axis.energy(ofChannel: $0) }
        let model = EDSLineModel.build(elements: els, axis: axis, beamEnergy: fx.beam, resolutionMnKaEV: fx.fwhmMnKa, escapePeaks: false)
        for g in model.groups { if let area = areas[g.id] {
            let col = EDSLineModel.column(of: g.lines, energies: energies, scale: axis.scale)
            for i in mu.indices { mu[i] += area * col[i] }
        } }
        var rng = SplitMix64(state: seed)
        return mu.map { poisson($0, &rng) }
    }

    /// `locked`: the generator's own axis (E1-E3's protocol: the fit is EDSFit's on the true axis); else refined, as the room runs.
    private static func input(seed: UInt64, quantify: [String], fitOnly: [String] = [], fitTo: Double? = nil,
                              locked: Bool = true, sn: Bool = false,
                              background: QuantificationMethod.Background = .empiricalWithAlEdge) -> PooledQuantificationInput {
        var m = QuantificationMethod()
        // The empirical continuum the pinned numbers were measured with (no longer the default).
        m.background = background; m.estimator = .leastSquares
        m.elements = quantify.map { .init(symbol: $0, role: .quantify, isManual: false) } + fitOnly.map { .init(symbol: $0, role: .fitOnly, isManual: false) }
        m.beamEnergyKeV = fx.beam
        m.absorptionCorrection = false
        if locked { m.lockEnergyAxis = true }
        m.fitToKeV = fitTo
        let axis = fx.axis
        let meta = SpectrumImageMetadata(fileName: "eds-realistic-l-sim.json", filePath: "", scanWidth: 1, scanHeight: 1,
                                         channelCount: axis.size, energyOffsetEV: axis.offset * 1000, energyDispersionEV: axis.scale * 1000)
        return PooledQuantificationInput(counts: counts(seed: seed, sn: sn), axis: axis, method: m, metadata: meta,
                                         regionName: "synthetic", pixelCount: 1)
    }

    private static func row(_ q: PooledQuantification, _ el: String) throws -> PooledQuantification.Row {
        try #require(q.rows.first { $0.element == el }, "\(el)")
    }

    // MARK: P1

    /// P1: 7 elements, default settings: the fit stops at 20 keV (the channel holding it) and Ti is unbiased - E1's 20 keV row,
    /// Ti 2972/3147/2984/3080/3060, mean 3049 +- 108 (z +0.45); re-measured with the broadened continuum step and the blurred Si K
    /// step of the generator: 2979/3134/2982/3074/3057, mean 3045; Expert 60 keV moves no other planted K-alpha's mean z by > 0.5.
    /// Mutation M1: `FitSettings.defaultFitTo` returning min(axis end, beam) (the fit forced to the axis end) - red (Ti z -2.28).
    @Test func testP1TheDefaultStopsAt20keVAndTiIsUnbiased() throws {
        let measured: [Double] = [2979, 3134, 2982, 3074, 3057]
        let ka = ["O", "Si", "Ti", "Ni", "Ge", "Cu", "Ga"]
        var tis: [Double] = [], sigmas: [Double] = []
        var z20 = [String: Double](), z60 = [String: Double]()
        for (i, seed) in Self.fx.seeds.enumerated() {
            let q = try PooledQuantifier.run(Self.input(seed: seed, quantify: Self.fx.listedSeven), tables: nil)
            #expect(q.fitRange.source == .defaultLimit)
            #expect(q.fitRange.toKeV == 20)
            #expect(isEqual(Self.fx.axis.energy(ofChannel: q.fit.channels.upperBound - 1), 20, accuracy: Self.fx.scale / 2))
            let ti = try Self.row(q, "Ti")
            #expect(isEqual(ti.net, measured[i], accuracy: 1), "seed \(seed)")
            tis.append(ti.net); sigmas.append(ti.sigma)
            let q60 = try PooledQuantifier.run(Self.input(seed: seed, quantify: Self.fx.listedSeven, fitTo: 60), tables: nil)
            for el in ka {
                let a = try Self.row(q, el), b = try Self.row(q60, el), truth = Self.fx.areas[el + "_Ka"]!
                z20[el, default: 0] += (a.net - truth) / a.sigma / 5
                z60[el, default: 0] += (b.net - truth) / b.sigma / 5
            }
        }
        let mean = tis.reduce(0, +) / 5, sigma = sigmas.reduce(0, +) / 5
        #expect((abs(mean - 3000) / sigma) < 1, "mean Ti \(mean) +- \(sigma)")
        for el in ka where el != "Ti" {
            #expect(abs(z60[el]! - z20[el]!) <= 0.5, "\(el): mean z \(z20[el]!) at 20 keV, \(z60[el]!) at 60 keV")
        }
    }

    /// SpectroKit#156: eXSpy's polynomial, chosen, on the same Al-free 80 keV pool stops at 20 keV like the
    /// empirical continuum. Band: the sixth-order polynomial reads Ti high here, as eXSpy's own model does: exSpy 0.3.2's line shapes
    /// with a sixth-order polynomial and non-negative areas over 0.2-20 keV read the noise-free expected counts' Ti as 3594.5 (planted
    /// 3000; a Python run for #159); over the whole 80 keV axis the same model reads 0, which is why the default range stops at 20 keV.
    /// Each seed is held to 3594.5 within 3 of its own sigma (the counting scatter; the kit's escape and sum columns are the model
    /// difference). Mutation: `FitRangeChoice` giving the polynomial the whole axis again - red (range and Ti).
    @Test func testP1bThePolynomialStopsAt20keVAndReadsTiAsExSpysModelDoes() throws {
        for seed in Self.fx.seeds {
            let q = try PooledQuantifier.run(Self.input(seed: seed, quantify: Self.fx.listedSeven, background: .wholeRangePolynomial6), tables: nil)
            #expect(q.method.background == .wholeRangePolynomial6)
            #expect(q.fitRange.source == .defaultLimit)
            #expect(q.fitRange.toKeV == 20)
            #expect(q.fit.backgroundLabel.hasPrefix("background: polynomial order 6"), "\(q.fit.backgroundLabel)")
            let ti = try Self.row(q, "Ti")
            print(String(format: "FITRANGE-POLYNOMIAL seed %llu Ti %.3f +- %.3f", seed, ti.net, ti.sigma))
            #expect(abs(ti.net - 3594.5) <= 3 * ti.sigma, "seed \(seed): Ti \(ti.net) +- \(ti.sigma)")
        }
    }

    /// The default fit (SpectroKit#60) on the same Al-free pools: the material it was not chosen on. Ti stays within the scatter of its counts where exSpy's
    /// polynomial reads 3594. Mutation: the smooth background with least squares - red.
    @Test func testP1cTheDefaultFitReadsTiRight() throws {
        var values: [Double] = [], sigmas: [Double] = []
        for seed in Self.fx.seeds {
            var i = Self.input(seed: seed, quantify: Self.fx.listedSeven)
            i.method.background = QuantificationMethod().background; i.method.estimator = QuantificationMethod().estimator
            let ti = try Self.row(PooledQuantifier.run(i, tables: nil), "Ti")
            print(String(format: "FITRANGE-DEFAULT seed %llu Ti %.3f +- %.3f", seed, ti.net, ti.sigma))
            #expect(abs(ti.net - 3000) <= 3 * ti.sigma, "seed \(seed): Ti \(ti.net) +- \(ti.sigma)")
            values.append(ti.net); sigmas.append(ti.sigma)
        }
        let mean = values.reduce(0, +) / Double(values.count), sigma = sigmas.reduce(0, +) / Double(sigmas.count)
        #expect(abs(mean - 3000) < sigma, "mean Ti \(mean) +- \(sigma)")
    }

    /// The price of a smooth curve: it takes up part of a line that nobody listed (docs/parity.md, "The background under the lines"). Of 3000 counts of
    /// Si K-alpha left out of the list it takes 35 % in the channels of the line (one FWHM either side) and 92 % over 0.6 keV either side; exSpy's polynomial 8
    /// and 61 %. Noise-free. The unlisted-line check names Si with both.
    @Test func testAForgottenLineGoesPartlyIntoTheBackground() throws {
        func share(_ change: (inout QuantificationMethod) -> Void) throws -> [Double] {
            func background(_ si: Double) throws -> [Double] {
                let axis = Self.fx.axis
                var mu = Self.fx.continuum, areas = Self.fx.areas
                areas = areas.filter { !$0.key.hasPrefix("Si_") }; areas["Si_Ka"] = si
                let model = EDSLineModel.build(elements: Self.fx.planted, axis: axis, beamEnergy: Self.fx.beam, resolutionMnKaEV: Self.fx.fwhmMnKa, escapePeaks: false)
                for g in model.groups { if let area = areas[g.id] {
                    let col = EDSLineModel.column(of: g.lines, energies: (0..<axis.size).map { axis.energy(ofChannel: $0) }, scale: axis.scale)
                    for i in mu.indices { mu[i] += area * col[i] }
                } }
                var i = Self.input(seed: 1, quantify: Self.fx.listedSeven.filter { $0 != "Si" })
                change(&i.method)
                i.counts = mu.map { UInt64($0.rounded()) }
                let q = try PooledQuantifier.run(i, tables: nil)
                if si > 0 {
                    let check = UnlistedLineChecker.check(proposal: try UnlistedLineChecker.propose(counts: i.counts.map { Double($0) }, quantification: q),
                                                          input: i, quantification: q)
                    print("FITRANGE-NAMED \(check.names)")
                    #expect(check.names.contains("Si"), "\(check.summary)")
                }
                return [0.04, 0.08, 0.6].map { w in (0..<axis.size).filter { abs(axis.energy(ofChannel: $0) - 1.74) < w }.reduce(0) { $0 + q.plotBackground[$1] } }
            }
            return try zip(background(3000), background(0)).map { ($0 - $1) / 3000 }
        }
        let smooth = try share { $0.background = QuantificationMethod().background; $0.estimator = QuantificationMethod().estimator }
        let polynomial = try share { $0.background = .wholeRangePolynomial6 }
        print("FITRANGE-FORGOTTEN Si: smooth \(smooth), polynomial \(polynomial)")
        #expect(abs(smooth[1] - 0.35) < 0.05 && smooth[1] > polynomial[1], "smooth \(smooth), polynomial \(polynomial)")
    }

    /// SpectroKit#156, replay: a method recorded before the default changed (version 1) with the polynomial and no typed range fit
    /// the whole axis, and still does; it decodes with its bytes and hash. A new method (version 2) with the polynomial stops at
    /// 20 keV. Mutation: `FitRangeChoice` ignoring the version - red (the stored method stops at 20 keV).
    @Test func testAStoredVersion1PolynomialMethodStillFitsTheWholeAxis() throws {
        let stored = #"{"absorptionCorrection":true,"background":"wholeRangePolynomial6","elements":[],"estimator":"leastSquares","kDate":"","kFactorSource":"computed","kSource":"","sigmaK":0.2,"typedK":[],"version":1}"#
        let old = try #require(QuantificationMethod.decode(stored))
        #expect(old.canonicalJSON == stored)
        #expect(old.hash == "c979f4462a1a763e24b8d31e8bb8664067d203cc90de0f4622983b045122239c")
        var input = Self.input(seed: Self.fx.seeds[0], quantify: Self.fx.listedSeven, background: .wholeRangePolynomial6)
        var m = old
        m.elements = input.method.elements; m.beamEnergyKeV = Self.fx.beam; m.absorptionCorrection = false; m.lockEnergyAxis = true
        input.method = m
        let replay = try PooledQuantifier.run(input, tables: nil)
        #expect(replay.fitRange.source == .polynomialWholeRange)
        #expect(replay.fitRange.toKeV == Self.fx.axis.highValue)
        #expect(replay.fit.channels.upperBound >= Self.fx.size - 1, "the whole axis: \(replay.fit.channels)")
        #expect(replay.footerLines.contains { $0.contains("whole range, eXSpy parity") }, "\(replay.footerLines)")
        var fresh = input
        fresh.method.version = QuantificationMethod.currentVersion
        #expect(fresh.method.version == 2)
        let now = try PooledQuantifier.run(fresh, tables: nil)
        #expect(now.fitRange.source == .defaultLimit && now.fitRange.toKeV == 20)
        #expect(QuantificationMethod().version == 2)
    }

    // MARK: P3

    /// P3: past the default, one fit to the axis end, stated per element (E3: Ti -7.5 ... -12.0 %, -2.2 ... -3.3 sigma; re-measured with
    /// the broadened continuum step and the blurred Si K step of the generator: -6.4 ... -11.7 %, -1.8 ... -3.2 sigma; every other
    /// element within 2 sigma), in the footer and the export, never in a sigma. On a 19.997 keV file (the weak-line sim, axis
    /// refined as the room runs, refined end up to 20.019 keV) no statement and no second fit; nor for a typed range.
    /// Mutation M1 (above) - red (the default reaches the axis end, no statement). Mutation M4: `FitRangeChoice` deciding the
    /// default on the used (refined) axis - red on the weak-line sim (a second fit "to 20.0024 keV" ran, lane C P3.log).
    @Test func testP3TheSensitivityStatementAppearsOnlyPastTheDefault() throws {
        for seed in Self.fx.seeds {
            let input = Self.input(seed: seed, quantify: Self.fx.listedSeven)
            let q = try PooledQuantifier.run(input, tables: nil)
            #expect(isEqual(try #require(FitRangeSensitivityCheck.alternative(for: q)), Self.fx.axis.highValue, accuracy: 1e-12))
            let s = try #require(FitRangeSensitivityCheck.run(input: input, quantification: q))
            #expect(s.failure == nil)
            for m in s.moves {
                let sd = try #require(m.inSigma)
                if m.element == "Ti" {
                    #expect((-0.125 ... -0.055).contains(try #require(m.relative)), "seed \(seed) Ti \(String(describing: m.relative))")
                    #expect((-3.4 ... -1.7).contains(sd), "seed \(seed) Ti \(sd) sigma")
                } else {
                    #expect(abs(sd) <= 2, "seed \(seed) \(m.element) \(sd) sigma")
                }
            }
            let shown = FitRangeSensitivityCheck.attaching(q, s)
            #expect(shown.footerLines.contains { $0.hasPrefix("range sensitivity (not in \u{03C3}): if fitted to 79.97 keV, ") }, "\(shown.footerLines)")
            #expect(shown.rows.map(\.sigma) == q.rows.map(\.sigma), "a statement, not a sigma term")
            #expect(SpectroscopyExport.csv(shown, regionName: "synthetic").contains("# range sensitivity (not in \u{03C3}): if fitted to 79.97 keV, "))
        }
        // A typed range: the user chose it, no statement.
        let typed = try PooledQuantifier.run(Self.input(seed: 0, quantify: Self.fx.listedSeven, fitTo: 30), tables: nil)
        #expect(FitRangeSensitivityCheck.alternative(for: typed) == nil)

        // The weak-line sim, 19.997 keV, refined as in the room.
        let url = EDXFixtures.dir.appendingPathComponent("eds-weakline-sim.json")
        let o = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let axis = EnergyAxis(offset: o["offset"] as! Double, scale: o["scale"] as! Double, size: o["size"] as! Int)
        for level in (o["levels"] as! [[String: Any]]) {
            var rng = SplitMix64(state: 2)
            let counts = (level["expected"] as! [Double]).map { Self.poisson($0, &rng) }
            var m = QuantificationMethod()
            m.background = .empiricalWithAlEdge; m.estimator = .leastSquares   // the Al-matrix continuum this was measured with (no longer the default)
            m.elements = ["Al", "Mg", "Si"].map { .init(symbol: $0, role: .quantify, isManual: false) } + [.init(symbol: "O", role: .fitOnly, isManual: false)]
            m.beamEnergyKeV = 200; m.absorptionCorrection = false
            let meta = SpectrumImageMetadata(fileName: "weakline", filePath: "", scanWidth: 1, scanHeight: 1, channelCount: axis.size,
                                             energyOffsetEV: axis.offset * 1000, energyDispersionEV: axis.scale * 1000)
            let input = PooledQuantificationInput(counts: counts, axis: axis, method: m, metadata: meta, regionName: "w", pixelCount: 1)
            let q = try PooledQuantifier.run(input, tables: nil)
            #expect(q.fitRange.source == .defaultReach)
            #expect(q.fitRange.toKeV == q.usedAxis.highValue, "the fit runs to the refined axis end, as before WP3c")
            #expect(FitRangeSensitivityCheck.alternative(for: q) == nil)
            #expect(FitRangeSensitivityCheck.run(input: input, quantification: q) == nil, "no second fit on a 20 keV file")
        }
    }

    // MARK: P4

    /// P4: the unlisted-line check at the new default. Four listed (O, Si, Ti, Ni): Ti at the bound, Ge, Cu and Ga named (A2: at% is shown with a caveat, not withheld), Ti's move many sigma (harness: +27.5 ... +29.4 against the 4-element row's sigma; E2's +27.8 ... +29.0 divided by
    /// the 7-element sigma). Mutation M1 (above) - red, through the pinned default (fitTo == 20); the withholding decision itself holds at
    /// both ranges, so this test guards the F1 premise at the default.
    @Test func testP4TheUnlistedCheckStillWithholdsAtTheDefault() throws {
        for seed in Self.fx.seeds {
            let input = Self.input(seed: seed, quantify: Self.fx.listedFour)
            let q = try PooledQuantifier.run(input, tables: Q.tables)
            #expect(q.fitSettings.fitTo == 20)
            let ti = try Self.row(q, "Ti")
            #expect(ti.atBound, "seed \(seed): Ti \(ti.net)")
            let proposal = try UnlistedLineChecker.propose(counts: input.counts.map { Double($0) }, quantification: q)
            let check = UnlistedLineChecker.check(proposal: proposal, input: input, quantification: q)
            #expect(Set(check.names).isSuperset(of: ["Ge", "Cu", "Ga"]), "seed \(seed): \(check.summary)")
            #expect(check.withholds, "\(check.summary)")
            let move = try #require(check.moves.first { $0.element == "Ti" }, "\(check.summary)")
            #expect(((move.after - move.before) / move.sigma) > 1, "seed \(seed)")
        }
    }

    // MARK: P5

    /// P5 (the part a unit test can hold; the byte-identical dumps of every 19.997 keV fixture, pristine vs new, are the lane's
    /// harness, P5-dump-{old,new}.log): on a file axis ending at or below 20 keV the default is exactly the old min(axis end, beam),
    /// whatever the refinement does to the used axis; past 20 keV it is 20.
    /// Mutation M4 (above) - red.
    @Test func testP5AxesEndingAt20keVKeepTheOldRange() {
        let file = EnergyAxis(offset: -0.478, scale: 0.005, size: 4096)                      // 19.997 keV
        #expect(FitSettings.defaultFitTo(axis: file, beamEnergy: 200) == file.highValue)
        let refined = EnergyAxis(offset: -0.4801, scale: 0.0050058, size: 4096)               // ends at 20.019 keV
        #expect(refined.highValue > 20)
        var m = QuantificationMethod()
        m.background = .empiricalWithAlEdge; m.estimator = .leastSquares   // the Al-matrix continuum this was measured with (no longer the default)
        let r = FitRangeChoice(method: m, fileAxis: file, usedAxis: refined, beamEnergy: 200)
        #expect(r.toKeV == refined.highValue)
        #expect(r.source == .defaultReach)
        #expect(r.footerText == "fit range 0.2\u{2013}20.0187 keV (default; the axis end)")
        let gms = EnergyAxis(offset: -0.4698, scale: 0.0050048, size: 4096)                   // 20.025 keV, as the demo GMS file (20.027)
        let g = FitRangeChoice(method: m, fileAxis: gms, usedAxis: gms, beamEnergy: 200)
        #expect(g.toKeV == 20); #expect(g.source == .defaultLimit)
        let beam = FitRangeChoice(method: m, fileAxis: Self.fx.axis, usedAxis: Self.fx.axis, beamEnergy: 15)
        #expect(beam.toKeV == 15); #expect(beam.source == .defaultReach)
        // SpectroKit#156: the polynomial takes the same default range; eXSpy's whole axis is a typed range.
        m.background = .wholeRangePolynomial6; m.estimator = .leastSquares
        let poly = FitRangeChoice(method: m, fileAxis: Self.fx.axis, usedAxis: Self.fx.axis, beamEnergy: 200)
        #expect(poly.toKeV == 20)
        #expect(poly.source == .defaultLimit)
        m.fitToKeV = Self.fx.axis.highValue
        let whole = FitRangeChoice(method: m, fileAxis: Self.fx.axis, usedAxis: Self.fx.axis, beamEnergy: 200)
        #expect(whole.toKeV == Self.fx.axis.highValue && whole.source == .typed)
    }
}
