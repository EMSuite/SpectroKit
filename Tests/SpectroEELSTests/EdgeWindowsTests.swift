//
//  EdgeWindowsTests.swift
//  Role: per-edge background and signal windows in the EELS model fit: the default rules, the unchanged joint fit, a planted C K, N K, O K
//        spectrum on a steep tail (windows against the one-range fit), the power-law preview, and the refusals.
//

import Foundation
import Testing
import SpectroCore
import SpectroEELS

struct EdgeWindowsTests {
    private let axis = EnergyAxis(offset: 150, scale: 0.75, size: 2020)

    private func planted(curved: Bool, backgroundScale: Double = 1, ratio: [Double] = [3.0, 1.0, 2.0]) throws -> (core: CoreLossSpectrumImage, mic: EELSMicroscope, truth: [Double]) {
        let mic = EELSMicroscope(beamEnergyKeV: 200, convergenceMrad: 10, collectionMrad: 20)
        let energies = (0 ..< axis.size).map { axis.energy(ofChannel: $0) }
        // the r = 3 plasmon tail; `curved` adds a shallower power law (E^-1, equal to the tail at 300 eV) that takes over higher up,
        // so no single power law fits 150 to 1664 eV, as on the real files
        let tail = 3.0e10 / pow(300.0, 3)
        var counts = energies.map { e in backgroundScale * (3.0e10 * pow(e, -3) + (curved ? tail * 300 / e : 0)) }
        let edges: [CoreLossEdge] = [.carbonK, .nitrogenK, .oxygenK]
        // the kit's own cross sections, so the planted amplitudes are the fitted quantity (2000 counts per channel for C at 30 eV above its onset)
        var unit = 0.0
        for (g, edge) in edges.enumerated() {
            let xs = EdgeCrossSection(table: GOSTable.bundled(edge)!, beamEnergyKeV: 200, convergenceMrad: 10, collectionMrad: 20)!
            let col = xs.differential(energies).map { $0 * axis.scale }
            if g == 0 { unit = 2000 / (ratio[0] * col[Int((edge.onsetEV + 30 - 150) / 0.75)]) }
            for k in 0 ..< axis.size { counts[k] += ratio[g] * unit * col[k] }
        }
        _ = mic
        let core = try CoreLossSpectrumImage(nx: 1, ny: 1, channels: axis.size, counts: counts, energyOffsetEV: 150, energyScaleEV: 0.75)
        return (core, mic, ratio)
    }

    private func defaultWindows() -> [EdgeWindows] {
        let c = EdgeWindows.defaults(onsetEV: 284, family: "K", precedingSignalEndEV: nil, nextOnsetEV: 401, axis: axis)
        let n = EdgeWindows.defaults(onsetEV: 401, family: "K", precedingSignalEndEV: c.signalEV.upperBound, nextOnsetEV: 532, axis: axis)
        let o = EdgeWindows.defaults(onsetEV: 532, family: "K", precedingSignalEndEV: n.signalEV.upperBound, nextOnsetEV: nil, axis: axis)
        return [c, n, o]
    }

    @Test func testDefaultRules() {
        let w = defaultWindows()
        func close(_ r: ClosedRange<Double>, _ lo: Double, _ hi: Double) -> Bool { abs(r.lowerBound - lo) < 1e-9 && abs(r.upperBound - hi) < 1e-9 }
        // C K: background 20 % of 284 = 56.8 eV wide ending at 279; signal 284 to 284 + max(28.4, 30)
        #expect(close(w[0].backgroundEV, 279 - 56.8, 279), Comment(rawValue: "\(w[0])"))
        #expect(close(w[0].signalEV, 284, 314))
        // N K: 80.2 eV wide ending 396 would start at 315.8, cut 5 eV above C's signal end (314) to 319; signal 401 to 441.1
        #expect(close(w[1].backgroundEV, 319, 396), Comment(rawValue: "\(w[1])"))
        #expect(close(w[1].signalEV, 401, 441.1))
        // O K: 106.4 clamps to 100 (527 - 100 = 427), cut at 441.1 + 5; signal 532 to 532 + 53.2
        #expect(close(w[2].backgroundEV, 446.1, 527), Comment(rawValue: "\(w[2])"))
        #expect(close(w[2].signalEV, 532, 585.2))
        // clamps: a 50 eV onset gives the 20 eV background floor, a 2000 eV one the 100 eV ceiling and the 150 eV signal ceiling
        let lowOnset = EdgeWindows.defaults(onsetEV: 100, family: "L", precedingSignalEndEV: nil, nextOnsetEV: nil, axis: axis)
        #expect(close(lowOnset.backgroundEV, 150, 150) && lowOnset.signalEV.lowerBound == 150)   // 75 to 95 eV and 120 to 150 eV lie below the axis start 150: clipped to it
        let mid = EdgeWindows.defaults(onsetEV: 200, family: "L", precedingSignalEndEV: nil, nextOnsetEV: nil, axis: axis)
        #expect(close(mid.backgroundEV, 155, 195) && close(mid.signalEV, 220, 250), Comment(rawValue: "\(mid)"))   // delayed: onset + 20; 20 eV -> 30 eV floor
        let high = EdgeWindows.defaults(onsetEV: 1400, family: "K", precedingSignalEndEV: nil, nextOnsetEV: nil, axis: axis)
        #expect(close(high.backgroundEV, 1295, 1395) && close(high.signalEV, 1400, 1540))
        // the axis end clips the signal window
        let edge = EdgeWindows.defaults(onsetEV: 1600, family: "K", precedingSignalEndEV: nil, nextOnsetEV: nil, axis: axis)
        #expect(edge.signalEV.upperBound <= 150 + 0.75 * 2019 + 1e-9)
        // the next onset cuts the signal window 5 eV below it
        let cut = EdgeWindows.defaults(onsetEV: 284, family: "K", precedingSignalEndEV: nil, nextOnsetEV: 300, axis: axis)
        #expect(close(cut.signalEV, 284, 295))
    }

    @Test func testWindowsAreCodable() throws {
        let w = EdgeWindows(backgroundEV: 200 ... 250, signalEV: 260 ... 300, secondBackgroundEV: 400 ... 420)
        let back = try JSONDecoder().decode(EdgeWindows.self, from: JSONEncoder().encode(w))
        #expect(back == w)
    }

    /// Without windows the joint fit is the one it was: the values recorded from the code before `edgeWindows` existed.
    ///
    /// Same platform, the two calls agree bit for bit. Across platforms the recorded intensities are compared at a relative 1e-9,
    /// not bit for bit: the fit's grid + Brent search on the exponent runs through libm's `pow`, `log` and `exp`, whose last bits
    /// differ between macOS releases, and the search turns that into a spread of up to 7e-11 relative (recorded on macOS 27,
    /// Apple M5; the macOS 15 and macOS 26 CI runners give `ciRunners`, the same on both). A change to the fit moves the
    /// intensities far more than 1e-9 (the kit's planted noise-free recovery is checked at 1e-9 in `EELSModelFitTests`).
    @Test func testFitWithoutWindowsIsUnchanged() throws {
        let all = ModelFixtures.pins["cases"] as! [String: [String: Any]]
        let c = try ModelFixtures.make("fel", all["fel"]!)
        let a = try EELSModelFit.fit(coreLoss: c.core, edges: c.edges, microscope: c.microscope)
        let b = try EELSModelFit.fit(coreLoss: c.core, edges: c.edges, microscope: c.microscope, edgeWindows: nil)
        #expect(a.pixels == b.pixels && a.backgrounds == b.backgrounds && a.residualSumOfSquares == b.residualSumOfSquares)
        #expect(a.edgeWindows == nil && a.fitRangeEV == nil && a.edgeBackgrounds == nil)
        let got = a.pixels.prefix(Self.recorded.count).map { $0[0].intensity! }
        #expect(Self.agrees(got, Self.recorded), Comment(rawValue: "\(got.map { String($0.bitPattern, radix: 16) })"))
    }

    /// The comparison itself: the CI runners' intensities agree with the recorded ones, a change of 1e-8 relative does not.
    @Test func testRecordedFitComparisonAbsorbsThePlatformSpreadOnly() {
        let ci = Self.ciRunners.map { Double(bitPattern: $0) }
        #expect(Self.agrees(ci, Self.recorded))
        #expect(!Self.agrees(Self.recorded.map { $0 * (1 + 1e-8) }, Self.recorded))
        #expect(!Self.agrees(Array(Self.recorded.dropLast()), Self.recorded))
    }

    private static let recorded: [Double] = [0x41286a2cbb917b26, 0x412d4c1e4b6979d8, 0x41311731d63b4f29, 0x413387d3d451918f, 0x4135f90b32d7e1fc, 0x41386a15123b16ed]
        .map { Double(bitPattern: $0) }
    /// The same six intensities from the macOS 15 (Xcode 26.0) and macOS 26 (newest Xcode) runners, CI run 40527509985.
    private static let ciRunners: [UInt64] = [4695119351891256641, 4696493679414801175, 4697561389139202842, 4698248180147518689, 4698935612723774201, 4699622849893547472]

    private static func agrees(_ got: [Double], _ want: [Double]) -> Bool {
        got.count == want.count && zip(got, want).allSatisfy { abs($0 - $1) <= 1e-9 * abs($1) }
    }

    @Test func testWindowsRecoverThePlantedRatioAndTheGlobalFitDoesNot() throws {
        let (core, mic, ratio) = try planted(curved: true)
        let edges: [CoreLossEdge] = [.carbonK, .nitrogenK, .oxygenK]
        let w = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, edgeWindows: defaultWindows())
        let g = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic)
        let iw = w.pixels[0].map { $0.intensity ?? .nan }, ig = g.pixels[0].map { $0.intensity ?? .nan }
        print("planted ratio 3:1:2 | per-edge windows: \(iw.map { $0 / iw[1] }) | global fit: \(ig.map { $0 / max(ig[1], 1e-300) }) intensities \(ig)")
        print("exponents per edge: \((0 ..< 3).map { w.exponent(pixel: 0, edge: $0)! })  fit ranges: \(w.fitRangeEV!)")
        for k in 0 ..< 3 { #expect(abs(iw[k] / iw[1] - ratio[k] / ratio[1]) <= 0.05 * ratio[k] / ratio[1], Comment(rawValue: "edge \(k): \(iw)")) }
        let globalOK = (0 ..< 3).allSatisfy { ig[1] > 0 && abs(ig[$0] / ig[1] - ratio[$0] / ratio[1]) <= 0.05 * ratio[$0] / ratio[1] }
        #expect(!globalOK, Comment(rawValue: "global \(ig)"))
        #expect(w.edgeWindows == defaultWindows() && w.fitRangeEV!.count == 3)
        #expect(w.modelCurve(pixel: 0)?.count == 2020)
        #expect((1.5 ... 4).contains(w.exponent(pixel: 0, edge: 0)!))   // between the tail (3) and the shallower part (1)
    }

    /// The real-file case: the N K default background window (319 to 396 eV) lies in the tail of C K, which dominates a weak background.
    @Test func testStrippingRecoversNKInsideTheCTail() throws {
        let (core, mic, ratio) = try planted(curved: true, backgroundScale: 0.02, ratio: [100, 1, 2])
        let edges: [CoreLossEdge] = [.carbonK, .nitrogenK, .oxygenK]
        let w = defaultWindows()
        // the C K tail under the N signal window against the N signal itself
        let energies = (0 ..< axis.size).map { axis.energy(ofChannel: $0) }
        func column(_ e: CoreLossEdge) -> [Double] {
            EdgeCrossSection(table: GOSTable.bundled(e)!, beamEnergyKeV: 200, convergenceMrad: 10, collectionMrad: 20)!.differential(energies).map { $0 * axis.scale }
        }
        let cc = column(.carbonK), nn = column(.nitrogenK)
        let rows = EdgeWindows.rows(w[1].signalEV, offset: 150, scale: 0.75, size: axis.size)
        let tailShare = rows.reduce(0.0) { $0 + ratio[0] * cc[$1] } / rows.reduce(0.0) { $0 + ratio[1] * nn[$1] }
        #expect(tailShare >= 0.10, Comment(rawValue: "C tail / N signal = \(tailShare)"))
        let s = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, options: EELSModelOptions(stripPrecedingEdges: true), edgeWindows: w)
        // without stripping (the default): the same fit of N K and O K alone, the C K edge left in the data
        let n = try EELSModelFit.fit(coreLoss: core, edges: [.nitrogenK, .oxygenK], microscope: mic, edgeWindows: [w[1], w[2]])
        let d = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, edgeWindows: w)
        #expect(d.pixels[0][1].intensity == n.pixels[0][0].intensity && d.pixels[0][2].intensity == n.pixels[0][1].intensity, "the default does not strip")
        #expect(!d.strippedPrecedingEdges && s.strippedPrecedingEdges && !d.methodName.contains("stripped") && s.methodName.contains("stripped"))
        let iS = s.pixels[0].map { $0.intensity ?? .nan }, iN = n.pixels[0].map { $0.intensity ?? .nan }
        print("C tail / N signal \(tailShare) | N K without stripping \(iN[0]) (planted-unit N \(iS[1])), O/N \(iN[1] / max(iN[0], 1e-300)) | with stripping C:N:O \(iS.map { $0 / iS[1] })")
        for k in 0 ..< 3 { #expect(abs(iS[k] / iS[1] - ratio[k] / ratio[1]) <= 0.05 * ratio[k] / ratio[1], Comment(rawValue: "edge \(k): \(iS)")) }
        #expect(abs(iN[0] / iS[1] - 1) > 0.2, Comment(rawValue: "unstripped N \(iN[0]) vs stripped \(iS[1])"))
    }

    /// Two edges 85 eV apart (Fe L1 846 and Cu L3 931 eV): the second default background window is empty by the first rule, so rule 2 applies.
    @Test func testCloseEdgesShareAWindowAndAreRecovered() throws {
        let fe = EdgeWindows.defaults(onsetEV: 846, family: "L", precedingSignalEndEV: nil, nextOnsetEV: 931, axis: axis)
        let plain = EdgeWindows.defaults(onsetEV: 931, family: "L", precedingSignalEndEV: fe.signalEV.upperBound, nextOnsetEV: nil, axis: axis)
        #expect(plain.backgroundEV.upperBound - plain.backgroundEV.lowerBound < 20 && plain.note == nil)
        let cu = EdgeWindows.defaults(onsetEV: 931, family: "L", precedingSignalEndEV: fe.signalEV.upperBound, nextOnsetEV: nil, axis: axis,
                                      precedingOnsetEV: 846, precedingBackgroundEV: fe.backgroundEV, precedingName: "Fe L")
        #expect(cu.backgroundEV == 846 ... 926 && cu.note == "background between Fe L's onset and this one: edges 85 eV apart", Comment(rawValue: "\(cu)"))
        // the stretch too short: the preceding edge's own window is reused
        let tight = EdgeWindows.defaults(onsetEV: 931, family: "L", precedingSignalEndEV: 915, nextOnsetEV: nil, axis: axis,
                                         precedingOnsetEV: 920, precedingBackgroundEV: fe.backgroundEV, precedingName: "Fe L")
        #expect(tight.backgroundEV == fe.backgroundEV && tight.note == "background shares Fe L's window: edges 11 eV apart", Comment(rawValue: "\(tight)"))
        // no fallback given: still empty, the fit refuses it
        #expect(plain.backgroundEV.upperBound - plain.backgroundEV.lowerBound < 20)

        let edges: [CoreLossEdge] = [.ironL1, .copperL3]
        let energies = (0 ..< axis.size).map { axis.energy(ofChannel: $0) }
        var counts = energies.map { 4.0e9 * pow($0, -2.5) }
        let planted = [1.0, 0.6]
        var peak = 0.0
        for (g, e) in edges.enumerated() {
            let col = EdgeCrossSection(table: GOSTable.bundled(e)!, beamEnergyKeV: 200, convergenceMrad: 10, collectionMrad: 20)!.differential(energies).map { $0 * axis.scale }
            if g == 0 { peak = 300 / col[Int((e.onsetEV + 40 - 150) / 0.75)] }
            for k in 0 ..< axis.size { counts[k] += planted[g] * peak * col[k] }
        }
        let core = try CoreLossSpectrumImage(nx: 1, ny: 1, channels: axis.size, counts: counts, energyOffsetEV: 150, energyScaleEV: 0.75)
        let mic = EELSMicroscope(beamEnergyKeV: 200, convergenceMrad: 10, collectionMrad: 20)
        let r = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, options: EELSModelOptions(stripPrecedingEdges: true), edgeWindows: [fe, cu])
        let i = r.pixels[0].map { $0.intensity ?? .nan }
        print("close edges: windows \(fe.backgroundEV) / \(cu.backgroundEV) note \(cu.note ?? "-") | Cu/Fe \(i[1] / i[0]) planted \(planted[1] / planted[0])")
        #expect(i[1] > 0 && abs(i[1] / i[0] - planted[1] / planted[0]) <= 0.10 * planted[1] / planted[0], Comment(rawValue: "\(i)"))
        #expect(r.edgeWindows?[1].note == cu.note)
    }

    @Test func testDefaultNotesAreNilInTheEasyCase() {
        #expect(defaultWindows().allSatisfy { $0.note == nil })
        let c = EdgeWindows.defaults(onsetEV: 284, family: "K", precedingSignalEndEV: nil, nextOnsetEV: 401, axis: axis,
                                     precedingOnsetEV: 100, precedingBackgroundEV: 150 ... 200, precedingName: "X")
        #expect(c.note == nil)
        let back = try? JSONDecoder().decode(EdgeWindows.self, from: JSONEncoder().encode(c))
        #expect(back == c)
    }

    @Test func testPreviewRecoversThePlantedExponent() throws {
        let energies = (0 ..< axis.size).map { axis.energy(ofChannel: $0) }
        let counts = energies.map { 3.0e10 * pow($0, -3) * axis.scale }
        let p = try EELSBackground.preview(counts: counts, axis: axis, window: 222.2 ... 279, extrapolateTo: 200 ... 320)
        #expect(abs(p.parameters.r - 3) <= 0.03, Comment(rawValue: "r = \(p.parameters.r)"))
        #expect(p.curve.count == p.channels.count && p.channels.lowerBound == Int(ceil((200 - 150) / 0.75)))
        let k = p.channels.lowerBound + 100
        #expect(abs(p.curve[100] / counts[k] - 1) <= 0.01)
        #expect(throws: (any Error).self) { _ = try EELSBackground.preview(counts: counts, axis: axis, window: 100 ... 200, extrapolateTo: 200 ... 320) }
    }

    @Test func testRefusals() throws {
        let (core, mic, _) = try planted(curved: false)
        let edges: [CoreLossEdge] = [.carbonK, .nitrogenK, .oxygenK]
        var w = defaultWindows()
        #expect(throws: EELSModelError.edgeWindowCountMismatch(expected: 3, got: 2)) {
            _ = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, edgeWindows: Array(w.prefix(2)))
        }
        w[1].signalEV = 300 ... 450                                   // runs into C's 284 to 314
        #expect(throws: EELSModelError.overlappingSignalWindows("C K", "N K")) {
            _ = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, edgeWindows: w)
        }
        w = defaultWindows(); w[2].signalEV = 1600 ... 1700           // beyond the axis end
        #expect(throws: EELSModelError.self) { _ = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, edgeWindows: w) }
        w = defaultWindows(); w[0].backgroundEV = 250 ... 251         // two channels
        #expect(throws: EELSModelError.self) { _ = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, edgeWindows: w) }
    }

    // MARK: Intensity uncertainty

    private struct SplitMix { var state: UInt64
        mutating func next() -> Double { state &+= 0x9E3779B97F4A7C15; var z = state; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; z ^= z >> 31; return (Double(z >> 11) + 0.5) / 9007199254740992 }
        mutating func normal() -> Double { sqrt(-2 * log(next())) * cos(2 * .pi * next()) }
        /// Poisson: Knuth below 30, the normal approximation (mean, sqrt mean) above, where it is within a percent of the variance.
        mutating func poisson(_ mean: Double) -> Double {
            if mean >= 30 { return max(0, mean + mean.squareRoot() * normal()) }
            let l = exp(-mean); var k = 0.0, p = 1.0
            repeat { k += 1; p *= next() } while p > l
            return k - 1
        }
    }

    /// The reported 1 sigma of each windowed edge intensity against the scatter of the fitted intensity over 300 seeded Poisson realizations.
    @Test func testIntensityStdMatchesTheScatter() throws {
        let (clean, mic, _) = try planted(curved: false)
        let edges: [CoreLossEdge] = [.carbonK, .nitrogenK, .oxygenK]
        var rng = SplitMix(state: 20261023)
        let runs = 300
        var fitted = [[Double]](repeating: [], count: 3), reported = [[Double]](repeating: [], count: 3)
        for _ in 0 ..< runs {
            let noisy = clean.counts.map { rng.poisson($0) }
            let core = try CoreLossSpectrumImage(nx: 1, ny: 1, channels: axis.size, counts: noisy, energyOffsetEV: 150, energyScaleEV: 0.75)
            let r = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, edgeWindows: defaultWindows())
            for g in 0 ..< 3 {
                let px = r.pixels[0][g]
                let i = try #require(px.intensity), sd = try #require(px.intensityStd)
                fitted[g].append(i); reported[g].append(sd)
            }
        }
        for g in 0 ..< 3 {
            let mean = fitted[g].reduce(0, +) / Double(runs)
            let sample = (fitted[g].reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(runs - 1)).squareRoot()
            let rep = reported[g].reduce(0, +) / Double(runs)
            #expect(fitted[g].allSatisfy { $0 > 0 })
            #expect(abs(rep / sample - 1) <= 0.15, Comment(rawValue: "edge \(g): sample \(sample) reported \(rep)"))
        }
    }

    /// Planted wrong models get a larger error and a warning; the right one gets neither. A peak at 550 eV that O K's cross section does not know (a near-edge
    /// structure, a hidden edge) puts the intensity 40 % off. By counting alone its error would fall to 0.2 % at 100 times the dose; now it stays at 6 %.
    /// That is still less than the 40 %, because the misfit is no noise: hence the warning.
    @Test func testAWrongModelHasALargeSigma() throws {
        let (clean, mic, _) = try planted(curved: false)
        let edges: [CoreLossEdge] = [.carbonK, .nitrogenK, .oxygenK]
        func fit(_ dose: Double, extra: Double) throws -> (pixel: EdgeIntensityPixel, warnings: [String]) {
            var rng = SplitMix(state: 7)
            let counts = clean.counts.enumerated().map { c, y -> Double in
                let e = 150 + 0.75 * Double(c)
                return rng.poisson(dose * (y + extra * y * exp(-pow((e - 550) / 4, 2))))
            }
            let core = try CoreLossSpectrumImage(nx: 1, ny: 1, channels: axis.size, counts: counts, energyOffsetEV: 150, energyScaleEV: 0.75)
            let r = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, edgeWindows: defaultWindows())
            return (r.pixels[0][2], r.fitWarnings(pixel: 0))
        }
        for dose in [1.0, 100] {
            let (right, quiet) = try fit(dose, extra: 0), (wrong, warnings) = try fit(dose, extra: 1)
            let truth = try #require(try fit(1e4, extra: 0).pixel.intensity) / 1e4 * dose
            let relative = { (p: EdgeIntensityPixel) throws -> Double in try #require(p.intensityStd) / #require(p.intensity) }
            #expect(abs(try #require(right.signalChi2) - 1) < 0.6, "\(dose): \(right)")
            #expect(try #require(wrong.signalChi2) > 3, "\(dose): \(wrong)")
            #expect(try relative(wrong) > 0.05)
            #expect(!quiet.contains { $0.hasPrefix("O K1") }, "\(quiet)")
            #expect(warnings.contains { $0.hasPrefix("O K1: the fit misses the counts in the signal window by more") }, "\(warnings)")
            #expect(warnings.filter { $0.hasPrefix("O K1: the fit misses") }.count == 1, "\(warnings)")
            print("EELS wrong model, dose \(dose): off by \(wrong.intensity! / truth - 1), sigma \(try relative(wrong)), right model \(try relative(right)), chi2 \(wrong.signalChi2!)")
        }
    }

    /// How often the warning comes, counted. On noisy spectra of the right model (100 each at a tenth, once and 100 times the dose) for at most 1 edge in 100.
    /// At 100 times the dose only C K has the right model: the C K tail under N K and O K is no power law, N K is off by more than twice its error for it,
    /// and the warning is due. On planted faults that move O K by more than twice its error, 40 spectra each: a broad bump (measured 38), a peak in the
    /// background window and a sharp peak at a twentieth of the dose (measured 40 each).
    @Test func testTheWarningFindsWrongModelsAndLeavesRightOnesAlone() throws {
        let (clean, mic, _) = try planted(curved: false)
        let edges: [CoreLossEdge] = [.carbonK, .nitrogenK, .oxygenK]
        func pixels(_ runs: Int, dose: Double, height: Double, at centre: Double, width: Double) throws -> EELSModelResult {
            var rng = SplitMix(state: 11)
            var counts: [Double] = []
            for _ in 0 ..< runs {
                for (c, y) in clean.counts.enumerated() {
                    let e = 150 + 0.75 * Double(c), bump = 1 + height * exp(-0.5 * pow((e - centre) / width, 2))
                    counts.append(rng.poisson(dose * y * bump))
                }
            }
            let core = try CoreLossSpectrumImage(nx: runs, ny: 1, channels: axis.size, counts: counts, energyOffsetEV: 150, energyScaleEV: 0.75)
            return try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, edgeWindows: defaultWindows())
        }
        for dose in [0.1, 1, 100] {
            let r = try pixels(100, dose: dose, height: 0, at: 550, width: 1)
            let warned = r.pixels.joined().filter { $0.signalMisfit == true || $0.backgroundMisfit == true }.count
            let perEdge = (0 ..< 3).map { g in r.pixels.filter { $0[g].signalMisfit == true || $0[g].backgroundMisfit == true }.count }
            print("EELS right model, dose \(dose): \(perEdge) of 100 C, N, O; \(warned) of 300 edges warned about, largest \(r.pixels.joined().map { $0.signalChi2! }.max()!)")
            #expect(perEdge[0] <= 1, "dose \(dose): \(perEdge)")
            if dose < 100 { #expect(warned <= 3, "dose \(dose): \(perEdge)") } else {
                func mean(_ f: (EdgeIntensityPixel) -> Double, _ g: Int) -> Double { r.pixels.map { f($0[g]) }.reduce(0, +) / 100 }
                let off = 3 * mean({ $0.intensity! }, 1) / mean({ $0.intensity! }, 0) - 1, sigma = mean({ $0.intensityStd! }, 1) / mean({ $0.intensity! }, 1)
                print("EELS N K on the C K tail, dose \(dose): off by \(off), sigma \(sigma)")
                #expect(abs(off) > 2 * sigma && perEdge[1] >= 90, "\(off) \(sigma) \(perEdge)")
            }
        }
        for (name, dose, height, centre, width) in [("broad bump", 1.0, 0.2, 560.0, 25.0), ("peak under the background", 10, 0.3, 515, 3), ("sharp peak, few counts", 0.05, 1, 550, 3)] {
            let r = try pixels(40, dose: dose, height: height, at: centre, width: width), right = try pixels(40, dose: dose, height: 0, at: 550, width: 1)
            let warned = (0 ..< 40).filter { p in r.fitWarnings(pixel: p).contains { $0.hasPrefix("O K1") } }.count
            func mean(_ r: EELSModelResult, _ f: (EdgeIntensityPixel) -> Double) -> Double { r.pixels.map { f($0[2]) }.reduce(0, +) / 40 }
            let off = mean(r) { $0.intensity! } / mean(right) { $0.intensity! } - 1, sigma = mean(r) { $0.intensityStd! } / mean(right) { $0.intensity! }
            print("EELS \(name): off by \(off), sigma \(sigma), warned \(warned) of 40, chi2 \(mean(r) { Double($0.signalChi2!) }) and \(mean(r) { Double($0.backgroundChi2!) })")
            #expect(abs(off) > 2 * sigma, "\(name): the premise")
            #expect(warned >= (name == "broad bump" ? 34 : 39), "\(name): \(warned)")
        }
    }

    /// The right model with narrow background windows, where the extrapolated background is the larger part of the error and is shared by all signal channels:
    /// Cu L3 after Co L3, Ni L3 after Fe L3, Al K alone and O K on a 20 eV window, 1000 spectra each. A test that forgets the background's error warns about
    /// 3 to 60 of 100. And a bump only in the background window is named there.
    @Test func testTheBackgroundsOwnErrorIsNoMisfit() throws {
        let mic = EELSMicroscope(beamEnergyKeV: 200, convergenceMrad: 10, collectionMrad: 20)
        func run(_ element: String, _ shell: String, _ background: ClosedRange<Double>, _ signal: ClosedRange<Double>, bump: Double = 0, at: Double = 0,
                 runs: Int) throws -> EELSModelResult {
            let edge = try #require(CoreLossEdge.bundled(element, shell)), first = background.lowerBound - 5, scale = 0.5
            let axis = EnergyAxis(offset: first, scale: scale, size: Int((signal.upperBound + 5 - first) / scale))
            let energies = (0 ..< axis.size).map { axis.energy(ofChannel: $0) }
            let table = try #require(GOSTable.bundled(edge))
            let xs = try #require(EdgeCrossSection(table: table, beamEnergyKeV: 200, convergenceMrad: 10, collectionMrad: 20))
            let column = xs.differential(energies), peak = try #require(column.max())
            let clean = zip(energies, column).map { e, c -> Double in
                let law: Double = 3000 * pow(e / edge.onsetEV, -3), off: Double = (e - at) / 4
                return law * (1 + bump * exp(-0.5 * off * off)) + 900 * c / peak
            }
            var rng = SplitMix(state: 5), counts: [Double] = []
            for _ in 0 ..< runs { counts += clean.map { rng.poisson($0) } }
            let core = try CoreLossSpectrumImage(nx: runs, ny: 1, channels: axis.size, counts: counts, energyOffsetEV: first, energyScaleEV: scale)
            return try EELSModelFit.fit(coreLoss: core, edges: [edge], microscope: mic, edgeWindows: [EdgeWindows(backgroundEV: background, signalEV: signal)])
        }
        let cases: [(String, String, ClosedRange<Double>, ClosedRange<Double>)] = [
            ("Cu", "L3", 881.9 ... 926, 951.0 ... 1044.1), ("Ni", "L3", 806.0 ... 850, 875.0 ... 960.0),
            ("Al", "K1", 1243.0 ... 1555, 1560.0 ... 1716.0), ("O", "K1", 507.0 ... 527, 532.0 ... 632.0)]
        for (element, shell, background, signal) in cases {
            let r = try run(element, shell, background, signal, runs: 1000)
            let inSignal = r.pixels.filter { $0[0].signalMisfit == true }.count, inBackground = r.pixels.filter { $0[0].backgroundMisfit == true }.count
            print("EELS right model, \(element) \(shell): \(inSignal) signal and \(inBackground) background warnings in 1000")
            #expect(inSignal <= 8 && inBackground <= 8, "\(element): \(inSignal) \(inBackground)")
        }
        let r = try run("O", "K1", 425.0 ... 527, 532.0 ... 585.0, bump: 0.03, at: 485, runs: 300)
        let background = r.pixels.indices.filter { p in r.fitWarnings(pixel: p).contains { $0.contains("background window") } }.count
        let signal = r.pixels.indices.filter { p in r.fitWarnings(pixel: p).contains { $0.contains("signal window") } }.count
        print("EELS bump in the background window: named there \(background), in the signal window \(signal) of 300")
        #expect(background >= 250 && signal < background / 2)
        for (p, pixel) in r.pixels.enumerated() {
            for w in r.fitWarnings(pixel: p) where w.contains("was enlarged") {
                let signal = w.contains("signal window") ? pixel[0].signalChi2 ?? 0 : 0, background = w.contains("in the background window") ? pixel[0].backgroundChi2 ?? 0 : 0
                #expect(max(signal, background) >= 1.1, "\(w)")
            }
        }
    }

    @Test func testJointFitHasNoIntensityStd() throws {
        let (core, mic, _) = try planted(curved: false)
        let r = try EELSModelFit.fit(coreLoss: core, edges: [.carbonK, .nitrogenK, .oxygenK], microscope: mic)
        #expect(r.pixels[0].allSatisfy { $0.intensity != nil && $0.intensityStd == nil })
    }

    /// The algebra of `intensityStd` against a numerical propagation: sigma_ref^2 = sum_k (dI/dy_k)^2 max(y_k, 0), the derivative a central
    /// difference of the refitted intensity over every background and signal channel of the edge (noise-free planted spectrum, strip off). Each window's
    /// part times its reduced chi-squared where that is above 1, worked out here from the fitted power law: it is with the exponent held on a bound.
    private func checkStdAgainstPerturbation(options: EELSModelOptions, onBound: [Bool]) throws {
        let (clean, mic, _) = try planted(curved: false)
        let edges: [CoreLossEdge] = [.carbonK, .nitrogenK, .oxygenK]
        let windows = defaultWindows()
        func fit(_ counts: [Double]) throws -> EELSModelResult {
            let core = try CoreLossSpectrumImage(nx: 1, ny: 1, channels: axis.size, counts: counts, energyOffsetEV: 150, energyScaleEV: 0.75)
            return try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, options: options, edgeWindows: windows)
        }
        let base = try fit(clean.counts)
        #expect(base.exponentAtBound[0] == onBound.contains(true))
        for (name, held) in zip(["C K1", "N K1", "O K1"], onBound) {
            #expect(base.fitWarnings(pixel: 0).contains { $0.hasPrefix("\(name): the background's exponent ended on the limit") } == held, "\(name)")
        }
        var largestFactor = 1.0
        for g in 0 ..< 3 {
            let w = windows[g]
            var rows = EdgeWindows.rows(w.backgroundEV, offset: 150, scale: 0.75, size: axis.size) .map { $0 }
            rows += EdgeWindows.rows(w.signalEV, offset: 150, scale: 0.75, size: axis.size).map { $0 }
            let signal = EdgeWindows.rows(w.signalEV, offset: 150, scale: 0.75, size: axis.size)
            let law = try #require(base.edgeBackgrounds?[0][g])
            var chi = 0.0
            for k in rows where !signal.contains(k) {
                let m = law.a * pow(150 + 0.75 * Double(k), -law.r) * 0.75
                chi += pow(clean.counts[k] - m, 2) / m
            }
            let backgroundFactor = max(1, chi / Double(rows.count - signal.count - (onBound[g] ? 1 : 2)))
            let signalFactor = Double(max(1, try #require(base.pixels[0][g].signalChi2)))
            largestFactor = max(largestFactor, backgroundFactor)
            var variance = 0.0
            for k in rows {
                let y = clean.counts[k], delta = 1e-4 * y
                var up = clean.counts, down = clean.counts
                up[k] += delta; down[k] -= delta
                let d = (try #require(fit(up).pixels[0][g].intensity) - #require(fit(down).pixels[0][g].intensity)) / (2 * delta)
                variance += d * d * max(y, 0) * (signal.contains(k) ? signalFactor : backgroundFactor)
            }
            let reported = try #require(base.pixels[0][g].intensityStd)
            #expect(try #require(base.pixels[0][g].intensity) > 0)
            #expect(abs(reported / variance.squareRoot() - 1) <= 1e-3, Comment(rawValue: "edge \(g): reported \(reported) reference \(variance.squareRoot())"))
        }
        #expect((largestFactor > 1.05) == onBound.contains(true), "\(largestFactor)")
    }

    @Test func testIntensityStdEqualsTheNumericalPropagation() throws {
        try checkStdAgainstPerturbation(options: EELSModelOptions(), onBound: [false, false, false])
    }

    /// r on a bound (the planted r = 3 lies below the range): r is fixed by the clamp, C is the variance of A alone. Before O K the tails of C and N lie
    /// under the window and make the slope steeper, so its r is inside the range.
    @Test func testIntensityStdWithTheExponentOnABound() throws {
        try checkStdAgainstPerturbation(options: EELSModelOptions(exponentRange: 3.5 ... 6), onBound: [true, true, false])
    }

    @Test func testIntensityStdIsNilAfterTheFirstEdgeWhenStripping() throws {
        let (core, mic, _) = try planted(curved: true)
        let r = try EELSModelFit.fit(coreLoss: core, edges: [.carbonK, .nitrogenK, .oxygenK], microscope: mic, options: EELSModelOptions(stripPrecedingEdges: true), edgeWindows: defaultWindows())
        #expect(r.pixels[0][0].intensityStd != nil && r.pixels[0][1].intensityStd == nil && r.pixels[0][2].intensityStd == nil)
    }

    /// The sentence about an exponent on its bound names the edge and comes only where a slope was fitted and the number has an error (SpectroKit#169): not
    /// for a pixel without counts, whose empty fit stays at r = 0, and not for the edges after a stripped one. A fit read back says the same.
    @Test func testTheSentenceAboutTheBoundIsForTheEdgeItConcerns() throws {
        let (clean, mic, _) = try planted(curved: false)
        let edges: [CoreLossEdge] = [.carbonK, .nitrogenK, .oxygenK]
        let core = try CoreLossSpectrumImage(nx: 2, ny: 1, channels: axis.size, counts: clean.counts + [Double](repeating: 0, count: axis.size),
                                             energyOffsetEV: 150, energyScaleEV: 0.75)
        func sentences(_ r: EELSModelResult, _ pixel: Int) -> [String] { r.fitWarnings(pixel: pixel).filter { $0.contains("ended on the limit") } }
        func fit(_ range: ClosedRange<Double>, strip: Bool = false) throws -> EELSModelResult {
            try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, options: EELSModelOptions(exponentRange: range, stripPrecedingEdges: strip),
                                 edgeWindows: defaultWindows())
        }
        let plain = try fit(0 ... 10)
        #expect(plain.exponentAtBound == [false, true], "the premise: the empty fit stays on the lower bound")
        #expect(plain.fitWarnings(pixel: 0).isEmpty && plain.fitWarnings(pixel: 1).isEmpty, "\(plain.fitWarnings(pixel: 1))")
        let held = try fit(3.5 ... 6)
        let slope = try #require(held.edgeBackgrounds?[0][2]).r
        #expect(slope > 3.501 && slope < 5.99, "the premise: O K's slope, with the tails of C and N under it, is inside the range: \(slope)")
        #expect(sentences(held, 0).map { String($0.prefix(4)) } == ["C K1", "N K1"] && sentences(held, 1).isEmpty, "\(sentences(held, 0))")
        let stripped = try fit(3.5 ... 6, strip: true)
        #expect(sentences(stripped, 0).count == 1 && sentences(stripped, 0).allSatisfy { $0.hasPrefix("C K1") }, "\(sentences(stripped, 0))")
        let back = try JSONDecoder().decode(EELSModelResult.self, from: JSONEncoder().encode(held))
        #expect(back.exponentRange == 3.5 ... 6 && back.fitWarnings(pixel: 0) == held.fitWarnings(pixel: 0))
        // Edge by edge, for a table with a row for each: only the edge concerned is flagged, and the pixel's sentences are the edges' in their order.
        func flags(_ r: EELSModelResult, _ pixel: Int) -> [Bool] { edges.indices.map { r.exponentAtBound(pixel: pixel, edge: $0) } }
        #expect(flags(held, 0) == [true, true, false] && flags(held, 1) == [false, false, false] && flags(plain, 0) == [false, false, false])
        #expect(held.fitWarnings(pixel: 0) == edges.indices.flatMap { held.fitWarnings(pixel: 0, edge: $0) } && held.fitWarnings(pixel: 0, edge: 2).isEmpty)
        for (pixel, edge) in [(-1, 0), (2, 0), (0, -1), (0, 3)] {
            #expect(!held.exponentAtBound(pixel: pixel, edge: edge) && held.fitWarnings(pixel: pixel, edge: edge).isEmpty, "\(pixel) \(edge)")
        }
        // The joint fit has one background: its flag is every edge's, and with no sigma there is no sentence.
        let joint = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, options: EELSModelOptions(exponentRange: 3.5 ... 6))
        #expect(joint.exponentAtBound == [true, true] && flags(joint, 0) == [true, true, true] && flags(joint, 1) == [false, false, false])
        #expect(joint.fitWarnings(pixel: 0).isEmpty)
    }

    /// An edge missed in both windows gets one sentence with both, and none on a spectrum that is said not to hold raw counts, where the slope's sentence stays.
    @Test func testOneSentenceForBothWindowsOfAnEdge() throws {
        let (clean, mic, _) = try planted(curved: false)
        let counts = clean.counts.enumerated().map { c, y -> Double in
            let e = 150 + 0.75 * Double(c)
            return 100 * y * (1 + exp(-pow((e - 550) / 4, 2)) + 0.5 * exp(-pow((e - 500) / 4, 2)))
        }
        let core = try CoreLossSpectrumImage(nx: 1, ny: 1, channels: axis.size, counts: counts, energyOffsetEV: 150, energyScaleEV: 0.75)
        let r = try EELSModelFit.fit(coreLoss: core, edges: [.carbonK, .nitrogenK, .oxygenK], microscope: mic, edgeWindows: defaultWindows())
        #expect(r.pixels[0][2].signalMisfit == true && r.pixels[0][2].backgroundMisfit == true, "the premise")
        let said = r.fitWarnings(pixel: 0, edge: 2)
        #expect(said.count == 1 && said[0].hasPrefix("O K1: the fit misses the counts in the signal window (\u{03C7}\u{00B2}/dof ")
            && said[0].contains(") and in the background window (\u{03C7}\u{00B2}/dof ") && said[0].contains(") by more than their noise. The \u{03C3} was enlarged"), "\(said)")
        #expect(r.fitWarnings(pixel: 0, edge: 2, rawCounts: false).isEmpty)
        let steep = try EELSModelFit.fit(coreLoss: core, edges: [.carbonK, .nitrogenK, .oxygenK], microscope: mic, options: EELSModelOptions(exponentRange: 3.5 ... 6),
                                         edgeWindows: defaultWindows())
        let slope = steep.fitWarnings(pixel: 0, edge: 0, rawCounts: false)
        #expect(slope.count == 1 && slope[0].hasPrefix("C K1: the background's exponent ended on the limit"), "\(slope)")
    }

    /// An edge above a background window without counts, as in one pixel of a map taken with few electrons: the fit takes no background off, and its sigma is the
    /// signal's alone. The result says so for that edge, and for no pixel that is empty altogether (SpectroKit#169).
    @Test func testAnEmptyBackgroundWindowUnderAnEdgeIsNamed() throws {
        let (clean, mic, _) = try planted(curved: false)
        let edges: [CoreLossEdge] = [.carbonK, .nitrogenK, .oxygenK], windows = defaultWindows()
        var counts = clean.counts.map { $0.rounded() }
        for k in 0 ..< axis.size where windows[1].backgroundEV.contains(axis.energy(ofChannel: k)) { counts[k] = 0 }
        let core = try CoreLossSpectrumImage(nx: 2, ny: 1, channels: axis.size, counts: counts + [Double](repeating: 0, count: axis.size), energyOffsetEV: 150, energyScaleEV: 0.75)
        let r = try EELSModelFit.fit(coreLoss: core, edges: edges, microscope: mic, edgeWindows: windows)
        #expect(r.edgeBackgrounds?[0][1]?.a == 0 && (r.pixels[0][1].intensity ?? 0) > 0, "the premise")
        let said = r.fitWarnings(pixel: 0, edge: 1)
        #expect(said.last?.hasPrefix("N K1: the fit found no background in its background window") == true && !r.exponentAtBound(pixel: 0, edge: 1), "\(said)")
        for edge in [0, 2] { #expect(!r.fitWarnings(pixel: 0, edge: edge).contains { $0.contains("found no background") }) }
        #expect(r.fitWarnings(pixel: 1).isEmpty)

        // Saved before the range was kept: the pixel's flag is set, for the empty window here, and no edge is named for its slope.
        var kept = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(r)) as? [String: Any])
        #expect(kept.removeValue(forKey: "exponentRange") != nil)
        let old = try JSONDecoder().decode(EELSModelResult.self, from: JSONSerialization.data(withJSONObject: kept))
        #expect(old.exponentRange == nil && old.exponentAtBound[0], "the premise")
        #expect(old.fitWarnings(pixel: 0) == r.fitWarnings(pixel: 0) && edges.indices.allSatisfy { !old.exponentAtBound(pixel: 0, edge: $0) }, "\(old.fitWarnings(pixel: 0))")
    }

    /// Counts from which a dark reference was taken off can add up to less than nothing, with single channels above zero: no background is found there either.
    @Test func testABackgroundWindowOfNoiseAroundZeroIsNamed() throws {
        let (clean, mic, _) = try planted(curved: false)
        let windows = defaultWindows()
        var counts = clean.counts.map { $0.rounded() }
        for k in 0 ..< axis.size where windows[1].backgroundEV.contains(axis.energy(ofChannel: k)) { counts[k] = k % 2 == 0 ? 3 : -4 }
        let core = try CoreLossSpectrumImage(nx: 1, ny: 1, channels: axis.size, counts: counts, energyOffsetEV: 150, energyScaleEV: 0.75)
        let r = try EELSModelFit.fit(coreLoss: core, edges: [.carbonK, .nitrogenK, .oxygenK], microscope: mic, edgeWindows: windows)
        #expect(r.edgeBackgrounds?[0][1]?.a == 0 && r.fitWarnings(pixel: 0, edge: 1).last?.hasPrefix("N K1: the fit found no background in") == true, "\(r.fitWarnings(pixel: 0))")
    }
}
