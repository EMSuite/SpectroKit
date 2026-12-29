//
//  SmoothBackgroundTests.swift
//  Role: The default fit since SpectroKit#60: a smooth curve on Kramers' law (`FlexibleContinuum`), fitted by Poisson maximum likelihood.
//        What it is for (a little Mg beside much Al), what it must not do (follow its own grid, hide a forgotten element, run up to
//        the beam energy), and the mathematics it rests on. docs/parity.md, "The background under the lines".
//

import Foundation
import SpectroCore
import SpectroTestSupport
import Testing
@testable import SpectroEDX

@MainActor
struct SmoothBackgroundTests {

    private static func pool(_ name: String, _ change: (inout PooledQuantificationInput) -> Void = { _ in }) throws -> (DemoEDXPoolTests.Case, PooledQuantification) {
        let c = DemoEDXPoolTests.named(name)
        var i = DemoEDXPoolTests.input(c, noiseFree: true)
        i.method.background = QuantificationMethod().background
        i.method.estimator = QuantificationMethod().estimator
        i.method.elements.append(.init(symbol: "Ga", role: .fitOnly, isManual: false))       // the matrix map holds a little
        change(&i)
        return (c, try PooledQuantifier.run(i, tables: DemoEDXPoolTests.tables))
    }

    private static func mgError(_ c: DemoEDXPoolTests.Case, _ q: PooledQuantification) -> Double { DemoEDXPoolTests.net(q, "Mg_Ka") / 100 / c.mg - 1 }

    // MARK: What it is for

    /// Mg beside 170 to 330 times as much Al K-alpha, noise-free, with a tail on the Al line that the fit does not model. Measured: -0.2 (L5), +1.6 (recipe A),
    /// -6.4 (matrix map) and +1.6 % (absorption truth); exSpy's polynomial with least squares reads +73 to +77 %.
    @Test(arguments: ["L5", "M_A", "M_matrix", "absorption-truth"])
    func aLittleMgBesideMuchAlIsRight(_ name: String) throws {
        let (c, q) = try Self.pool(name)
        let (_, old) = try Self.pool(name) { $0.method.background = .wholeRangePolynomial6; $0.method.estimator = .leastSquares }
        let mg = Self.mgError(c, q), before = Self.mgError(c, old)
        DemoEDXPoolTests.say(String(format: "%@ Mg %+.4f, exSpy's polynomial %+.4f", name, mg, before))
        #expect(abs(mg) <= 0.12, "\(name): Mg \(mg)")
        #expect(before > 0.6, "\(name): with the polynomial \(before)")
        #expect(q.fit.exit == "converged")
    }

    /// The matrix map holds 138 counts of Ga L-alpha at 1.10 keV; nobody listing Ga costs Mg another 8 %: -14 % where it reads -6 % with Ga. With the smooth curve
    /// and least squares in place of maximum likelihood, Mg is always warned about.
    @Test func anUnlistedNeighbourAndTheOtherEstimator() throws {
        let (c, q) = try Self.pool("M_matrix") { $0.method.elements.removeAll { $0.symbol == "Ga" } }
        let (_, old) = try Self.pool("M_matrix") { $0.method.elements.removeAll { $0.symbol == "Ga" }; $0.method.background = .wholeRangePolynomial6; $0.method.estimator = .leastSquares }
        DemoEDXPoolTests.say(String(format: "M_matrix without Ga: Mg %+.4f, polynomial %+.4f", Self.mgError(c, q), Self.mgError(c, old)))
        #expect(abs(Self.mgError(c, q) + 0.144) < 0.02)
        #expect(old.warnings.contains { $0.contains("The default fit comes closer for Mg beside Al") }, "\(old.warnings)")
        let (d, squares) = try Self.pool("M_A") { $0.method.estimator = .leastSquares }
        #expect(Self.mgError(d, squares) < -0.2)
        #expect(squares.warnings.contains { $0.hasPrefix("Mg lies on the low-energy side of Al") && $0.contains("can move Mg by more than its") }, "\(squares.warnings)")
    }

    /// Strong lines do not move: alloys with much Mg stay within 2 %. A little Si beside much Al stays low, by 10 to 11 % with the axis locked, less than with exSpy's
    /// polynomial (13 to 14 %): the smooth curve takes part of the line that far down the Al line's flank.
    @Test func strongLinesStayRight() throws {
        for (name, isStrong) in [("L6", true), ("L7", true), ("L5", false), ("M_A", false)] {
            let (c, q) = try Self.pool(name)
            let e = DemoEDXPoolTests.net(q, "Si_Ka") / 100 / c.si - 1
            DemoEDXPoolTests.say(String(format: "%@ Mg %+.4f, Si %+.4f", name, Self.mgError(c, q), e))
            if isStrong {
                #expect(abs(Self.mgError(c, q)) <= 0.02 && abs(e) <= 0.02, "\(name): Mg \(Self.mgError(c, q)), Si \(e)")
            } else {
                let (_, old) = try Self.pool(name) { $0.method.background = .wholeRangePolynomial6; $0.method.estimator = .leastSquares }
                #expect(abs(e) <= 0.13 && abs(e) < abs(DemoEDXPoolTests.net(old, "Si_Ka") / 100 / c.si - 1), "\(name): Si \(e)")
            }
        }
    }

    // MARK: What it must not do

    /// The answer does not hang on where the grid stands: ending the fit at 17, 18.3 or 19.1 keV moves every knot, and Mg by under 2 %. (An
    /// unpenalised spline of the same width moved it by 40 %.) Mutation: the penalty rows left out of the fit - red.
    @Test func theGridDoesNotDecideTheAnswer() throws {
        let reference = try Self.pool("M_A"), mg = Self.mgError(reference.0, reference.1)
        for end in [17, 18.3, 19.1] {
            let (c, q) = try Self.pool("M_A") { $0.method.fitToKeV = end }
            #expect(abs(Self.mgError(c, q) - mg) <= 0.02, "to \(end) keV: \(Self.mgError(c, q)), to 20 keV \(mg)")
        }
    }

    /// Copper, gallium and germanium left out of the list are named as before: the check looks with its own background.
    /// Mutation: `proposerSettings` handing the proposer the reported fit's smooth curve - red.
    @Test func aForgottenElementIsStillNamed() throws {
        let o = EDXFixtures.jsonObject("eds-unlisted-sim.json")
        let expected = o["expected"] as! [Double]
        let axis = EnergyAxis(offset: o["offset"] as! Double, scale: o["scale"] as! Double, size: expected.count)
        var m = QuantificationMethod()
        m.elements = ["O", "Si", "Ti", "Ni"].map { .init(symbol: $0, role: .quantify, isManual: false) }
        m.beamEnergyKeV = 200; m.absorptionCorrection = false; m.lockEnergyAxis = true
        let meta = SpectrumImageMetadata(fileName: "unlisted", filePath: "", scanWidth: 1, scanHeight: 1, channelCount: axis.size,
                                         energyOffsetEV: axis.offset * 1000, energyDispersionEV: axis.scale * 1000)
        let input = PooledQuantificationInput(counts: expected.map { UInt64($0.rounded()) }, axis: axis, method: m, metadata: meta, regionName: "u", pixelCount: 1)
        let q = try PooledQuantifier.run(input, tables: nil)
        if case .continuum = UnlistedLineChecker.proposerSettings(q).background {} else { Issue.record("the check runs on the reported fit's background") }
        let check = UnlistedLineChecker.check(proposal: try UnlistedLineChecker.propose(counts: input.counts.map { Double($0) }, quantification: q), input: input, quantification: q)
        #expect(Set(["Cu", "Ga", "Ge"]).isSubset(of: Set(check.names)), "\(check.summary)")
    }

    /// The fit ends at 95 % of the beam energy at the latest, also when a longer range is typed, and says so; the other backgrounds keep the beam energy.
    /// A few pile-up counts up there then leave the lines alone. Mutation: the range given the whole beam energy - red.
    @Test func theFitEndsBelowTheBeamEnergy() throws {
        let axis = EnergyAxis(offset: 0, scale: 0.01, size: 2048), beam = 5.0
        let model = EDSLineModel.build(elements: ["C", "Si", "Ti"], axis: axis, beamEnergy: beam, resolutionMnKaEV: 130, escapePeaks: false)
        var mu = (0..<axis.size).map { i -> Double in let e = axis.energy(ofChannel: i); return e > 0.1 && e < beam ? 400 * (beam - e) / e : 0 }
        for g in model.groups { if let area = ["C_Ka": 2e5, "Si_Ka": 1e6, "Ti_Ka": 2e4][g.id] {
            let col = EDSLineModel.column(of: g.lines, energies: (0..<axis.size).map { axis.energy(ofChannel: $0) }, scale: axis.scale)
            for i in mu.indices { mu[i] += area * col[i] }
        } }
        func run(_ to: Double?, _ background: QuantificationMethod.Background, pileUp: Double = 0) throws -> PooledQuantification {
            var m = QuantificationMethod()
            m.background = background; m.fitToKeV = to
            m.elements = ["C", "Si", "Ti"].map { .init(symbol: $0, role: .quantify, isManual: false) }
            m.beamEnergyKeV = beam; m.absorptionCorrection = false; m.lockEnergyAxis = true
            let meta = SpectrumImageMetadata(fileName: "sem", filePath: "", scanWidth: 1, scanHeight: 1, channelCount: axis.size, energyOffsetEV: 0, energyDispersionEV: 10)
            return try PooledQuantifier.run(PooledQuantificationInput(counts: mu.map { UInt64(($0 + pileUp).rounded()) }, axis: axis, method: m, metadata: meta,
                                                                      regionName: "sem", pixelCount: 1), tables: nil)
        }
        for typed in [nil, 10.0] {
            let q = try run(typed, .flexible, pileUp: 3)
            #expect(isEqual(q.fitRange.toKeV, 4.75, accuracy: 1e-9) && axis.energy(ofChannel: q.fit.channels.upperBound - 1) <= 4.76)
            #expect(q.footerLines.contains { $0.hasPrefix("fit range") && $0.contains("95 % of the beam energy") }, "\(q.footerLines)")
            let ti = DemoEDXPoolTests.net(q, "Ti_Ka")
            #expect(abs(ti / 2e4 - 1) < 0.05, "Ti \(ti)")
        }
        #expect(try run(10, .wholeRangePolynomial6).fitRange.toKeV == 5)
    }

    /// Hardly any counts: a number for every element, none of them negative, and no trap.
    @Test func hardlyAnyCounts() throws {
        for total in [0.0, 3, 200] {
            let c = DemoEDXPoolTests.named("M_A"), all = c.expected.reduce(0, +)
            var i = DemoEDXPoolTests.input(c, noiseFree: true)
            i.method.background = .flexible; i.method.estimator = .poissonMaximumLikelihood
            // Every channel's share of the total, rounded with what is left over carried on: whole counts, as sparse as real ones.
            var carried = 0.0
            i.counts = c.expected.map { carried += $0 * total / all; let whole = carried.rounded(.down); carried -= whole; return UInt64(whole) }
            guard let q = try? PooledQuantifier.run(i, tables: DemoEDXPoolTests.tables) else {        // a refusal with a reason is an answer for a few counts
                #expect(total < 200, "\(total) counts are refused"); continue
            }
            #expect(q.fit.values.allSatisfy { $0.isFinite && $0 >= 0 }, "\(total) counts: \(q.fit.values)")
        }
    }

    // MARK: The mathematics

    private static let energies = (0..<1981).map { 0.2 + 0.01 * Double($0) }

    /// The splines add up to Kramers' law, none is negative, and the penalty is the integral of the squared second derivative: 0 for a straight line in u,
    /// 4 u for u^2.
    @Test func theSplinesAndTheirCurvature() throws {
        let form = FlexibleContinuum(beamEnergy: 200)
        let b = form.basis(energies: Self.energies, counts: nil, resolutionMnKaEV: 130, scale: 0.01)
        for i in stride(from: 0, to: Self.energies.count, by: 97) + [Self.energies.count - 1] {
            let sum = b.columns.reduce(0.0) { $0 + $1[i] }, e = Self.energies[i]
            let kramers: Double = (200 - e) / e / 99 * 0.01
            #expect(abs(sum / kramers - 1) < 1e-12, "\(e) keV")
        }
        #expect(b.columns.allSatisfy { $0.allSatisfy { $0 >= 0 } })
        let n = b.columns.count, intervals = n - 3
        // Greville points and the coefficients of u^2 (du = 1): the products of the knots two by two, averaged.
        let t: [Double] = (0..<(n + 4)).map { Double(min(max($0 - 3, 0), intervals)) }
        var line = [Double](), square = [Double]()
        for i in 0..<n {
            let a = t[i + 1], b = t[i + 2], c = t[i + 3]
            let pairs: Double = a * b + a * c + b * c
            line.append((a + b + c) / 3)
            square.append(pairs / 3)
        }
        func roughness(_ c: [Double]) -> Double { b.penalty.curvature.times(c).reduce(0) { $0 + $1 * $1 } }
        let unit = roughness((0..<n).map { $0 == n / 2 ? 1 : 0 })
        #expect(roughness(line) < 1e-20 * unit * Double(n * n))
        // In units of the interval h: integral of (d2/dx2 x^2)^2 = 4 per interval, and roughness scales with h^-3; the unit spline gives 8/3 h^-3 in the interior.
        let ratio = roughness(square) / unit, exact: Double = 1.5 * Double(intervals)
        #expect(abs(ratio - exact) < 1e-6 * exact, "\(ratio), exact \(exact)")
    }

    /// The promise of the strength: on a bare continuum the curve spends one degree of freedom per width h, whatever the counts: 100 times the counts is the
    /// same curve. Mutation: the penalty's strength without the counts - red.
    @Test func oneDegreeOfFreedomPerWidth() throws {
        let form = FlexibleContinuum(beamEnergy: 200)
        var spent: [Double] = []
        for level in [2.0, 200] {
            let counts = Self.energies.map { level * (200 - $0) / $0 }
            let b = form.basis(energies: Self.energies, counts: counts, resolutionMnKaEV: 130, scale: 0.01)
            let n = b.columns.count
            // trace of (X'WX + P'P)^-1 X'WX, column by column: the fit of each column's own data.
            let x = ColumnMatrix(columns: b.columns).scalingRows(counts.map { 1 / $0.squareRoot() })
            let stacked = x.stacked(on: b.penalty.rows(poisson: true, areas: 0))
            var rhs = ColumnMatrix(rows: stacked.rows, cols: n)
            for j in 0..<n { for i in 0..<x.rows { rhs[i, j] = x[i, j] } }
            let (fit, _) = try #require(FitLinearAlgebra.leastSquares(stacked, rhs))
            spent.append((0..<n).reduce(0) { $0 + fit[$1, $1] })
        }
        // Widths in the range: 4 FWHM up to where a quarter of the energy is wider, then ln(E) / 0.25.
        var widths = 0.0
        for i in 1..<Self.energies.count {
            let e = Self.energies[i] - 0.005
            widths += 0.01 / max(4 * XRayLines.fwhm(resolutionMnKaEV: 130, atEnergy: e)!, 0.25 * e)
        }
        DemoEDXPoolTests.say("degrees of freedom \(spent), widths \(widths)")
        #expect(abs(spent[0] - spent[1]) < 0.3)
        #expect(spent[1] > widths && spent[1] < widths + 2, "\(spent[1]) for \(widths) widths (the ends cost up to 2 more)")
    }
}
