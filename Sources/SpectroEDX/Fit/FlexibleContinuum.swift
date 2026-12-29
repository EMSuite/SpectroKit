//
//  FlexibleContinuum.swift
//  Role: The smooth background of the spectrum fit (`QuantificationMethod.Background.flexible`, the default since SpectroKit#60):
//        Kramers' law times a curve held smooth by a penalty, fitted jointly with the lines. It knows nothing of the specimen.
//
//      B(E) = K(E) * sum_k c_k N_k(u(E)),   K(E) = (E0 - E) / E,   c_k >= 0,   du = dE / h(E),
//
//  N_k the cubic B-splines on a uniform grid of u, two intervals to a width h, h = max(4 FWHM, a quarter of the energy). The fit
//  minimises its misfit plus  integral lambda(u) (d2/du2 sum c N)^2 du  (penalised splines: Eilers and Marx, Statistical Science 11
//  (1996) 89; the integrated curvature is Reinsch's smoothing spline, Numerische Mathematik 10 (1967) 177). For a smoothing spline of
//  penalty lambda on data that carry the information I per unit u, the curve spends  1 / (2 sqrt 2) (I / lambda)^(1/4)  degrees of
//  freedom per unit u (Silverman, Annals of Statistics 12 (1984) 898). Asking for ONE per width h gives lambda = I / 64, and nothing is
//  left to tune but h. A line is one FWHM wide, so a curve with one degree of freedom in four FWHM can take up little of it; above
//  about 1.5 keV the quarter of the energy is wider, where the continuum is smooth.
//
//  I is the background's own information (the running minimum of the smoothed counts stands for it): with the counts of the lines the
//  penalty would weaken under every strong line, just where the curve must be carried across.
//
//  Why it exists: a sixth-order polynomial over 0.2-20 keV (eXSpy's) cannot follow the bend of the continuum near 1 keV, where the
//  detector's window and the specimen's absorption take over from Kramers' law. It runs too low under Mg K-alpha, on simulated Al
//  alloys and in real spectra. An unpenalised spline of the same width follows it, but the answer then hangs on where its knots
//  happen to stand (Mg between +5 and -50 %). docs/parity.md, "The background under the lines", has the comparison.
//
//  A stored method holds the name `flexible` only. Changing a number below changes what a stored method gives: add a new
//  case of `QuantificationMethod.Background` instead.
//

import Foundation
import SpectroCore

public nonisolated struct FlexibleContinuum: Sendable, Equatable {
    /// Beam energy E0 in keV (the continuum ends there).
    package var beamEnergy: Double
    /// The width h over which the curve has one degree of freedom: this many line widths (FWHM at that energy), or
    package var lineWidths: Double
    /// this fraction of the energy, whichever is wider.
    package var relativeWidth: Double

    /// The fitted range ends here at the latest, as a fraction of the beam energy: at E0 the continuum is 0, and a few pile-up counts there
    /// would weigh more than all lines in a maximum-likelihood fit.
    package static let highestFractionOfBeam = 0.95
    private static let intervalsPerWidth = 2.0

    package init(beamEnergy: Double, lineWidths: Double = 4, relativeWidth: Double = 0.25) {
        self.beamEnergy = beamEnergy; self.lineWidths = lineWidths; self.relativeWidth = relativeWidth
    }

    /// The columns over the fitted channels and the penalty on their coefficients.
    package struct Basis: Sendable {
        package var columns: [[Double]]
        package var names: [String]
        package var penalty: RoughnessPenalty
    }

    private func width(_ e: Double, _ r: Double, _ range: Double) -> Double {
        // A hundredth of the fitted range at least, so a width of 0 or below cannot ask for endless intervals.
        max(lineWidths * (XRayLines.fwhm(resolutionMnKaEV: r, atEnergy: e) ?? r / 1000), relativeWidth * e, range / 100)
    }

    /// Kramers' factor, 1 at 2 keV; 0 at 0 keV and below and at the beam energy and above.
    private func kramers(_ e: Double) -> Double {
        let reference = (beamEnergy - 2) / 2
        return e > 0 ? max(beamEnergy - e, 0) / e / (reference.isFinite && reference > 0 ? reference : 1) : 0
    }

    /// - energies: the fitted channels, ascending. - counts: their counts, for the penalty's strength; nil builds the columns with a zero penalty
    ///   (a plot of coefficients already fitted). - scale: keV per channel; the columns are counts per channel.
    package func basis(energies: [Double], counts: [Double]?, resolutionMnKaEV r: Double, scale: Double) -> Basis {
        let n = energies.count
        guard n > 1, let lo = energies.first, let hi = energies.last, hi > lo else {
            return Basis(columns: [], names: [], penalty: RoughnessPenalty(curvature: ColumnMatrix(rows: 0, cols: 0), unweighted: [], poisson: [], start: []))
        }
        // u at every channel (midpoint rule between channels).
        var u = [Double](repeating: 0, count: n)
        for i in 1..<n { u[i] = u[i - 1] + (energies[i] - energies[i - 1]) / width((energies[i] + energies[i - 1]) / 2, r, hi - lo) }
        let intervals = max(Int((u[n - 1] * Self.intervalsPerWidth).rounded(.up)), 4)
        let du = u[n - 1] / Double(intervals), columnCount = intervals + 3
        // Clamped cubic knots: t[i] = (i - 3) du, held to the two ends.
        let t = (0...(intervals + 6)).map { Double(min(max($0 - 3, 0), intervals)) * du }

        let k = energies.map { kramers($0) * scale }
        var values = [[Double]](repeating: [Double](repeating: 0, count: n), count: columnCount)
        for i in 0..<n where k[i] > 0 {
            let s = 3 + min(max(Int(u[i] / du), 0), intervals - 1)      // t[s] <= u < t[s + 1]; the last channel is in the last interval
            var b = [1.0, 0, 0, 0]
            for d in 1...3 {                                            // Cox-de Boor: the four splines that are not 0 there
                var carried = 0.0
                for j in 0..<d {
                    let right = t[s + j + 1], left = t[s + j + 1 - d]
                    let part = b[j] / (right - left)
                    b[j] = carried + (right - u[i]) * part
                    carried = (u[i] - left) * part
                }
                b[d] = carried
            }
            for j in 0...3 { values[s - 3 + j][i] = k[i] * max(b[j], 0) }
        }

        // The curve's second derivative is a straight line in each interval, so its values at the interval ends give the integral of its
        // square exactly (two Gauss points). One coefficient at a time: differentiate the unit coefficient twice.
        var rows = [[Double]](repeating: [Double](repeating: 0, count: 2 * intervals), count: columnCount)
        let near = (1 - 1 / 3.0.squareRoot()) / 2, half = (du / 2).squareRoot()
        for c in 0..<columnCount {
            func unit(_ i: Int) -> Double { i == c ? 1 : 0 }
            func first(_ i: Int) -> Double { 3 * (unit(i) - unit(i - 1)) / (t[i + 3] - t[i]) }
            func second(_ knot: Int) -> Double { let i = knot + 2; return 2 * (first(i) - first(i - 1)) / (t[i + 2] - t[i]) }
            for q in max(c - 4, 0)..<min(c + 2, intervals) {
                let a = second(q), b = second(q + 1)
                rows[c][2 * q] = half * (a + near * (b - a))
                rows[c][2 * q + 1] = half * (b + near * (a - b))
            }
        }
        var penalty = RoughnessPenalty(curvature: ColumnMatrix(columns: rows), unweighted: [Double](repeating: 0, count: 2 * intervals),
                                       poisson: [Double](repeating: 0, count: 2 * intervals), start: [Double](repeating: 0, count: columnCount))
        if let counts {
            let floor = Self.backgroundLevel(energies: energies, counts: counts, resolutionMnKaEV: r, scale: scale)
            var i = 0
            for q in 0..<intervals { for (p, x) in [near, 1 - near].enumerated() {
                let at = (Double(q) + x) * du
                while i < n - 2, u[i + 1] < at { i += 1 }
                // Channels per unit u, times the square of what a coefficient of 1 puts into a channel.
                let information = k[i] * k[i] / (u[i + 1] - u[i])
                penalty.unweighted[2 * q + p] = (information / 64).squareRoot()
                penalty.poisson[2 * q + p] = (information / floor[i] / 64).squareRoot()
            } }
            i = 0
            for c in 0..<columnCount {
                let centre = (t[c + 1] + t[c + 2] + t[c + 3]) / 3
                while i < n - 1, u[i] < centre { i += 1 }
                penalty.start[c] = k[i] > 0 ? floor[i] / k[i] : 0
            }
        }
        return Basis(columns: values, names: (0..<columnCount).map { "smooth continuum \($0)" }, penalty: penalty)
    }

    /// Counts per channel that stand for the background alone: the running minimum over 1.5 line widths to either side of the counts smoothed over
    /// one, smoothed again; half a count at least, so that an empty stretch asks for a stiff curve and not for one of no stiffness. The penalty depends on its fourth root, so a factor of 2 here is 19 % in the width h.
    package static func backgroundLevel(energies: [Double], counts: [Double], resolutionMnKaEV r: Double, scale: Double) -> [Double] {
        let n = min(energies.count, counts.count)
        let widths = (0..<n).map { max((XRayLines.fwhm(resolutionMnKaEV: r, atEnergy: energies[$0]) ?? r / 1000) / scale, 1) }
        func mean(_ v: [Double], _ halfWidths: Double) -> [Double] {
            var sum = [0.0]; sum.reserveCapacity(n + 1)
            for x in v { sum.append(sum[sum.count - 1] + x) }
            return (0..<n).map { i in
                let h = Int((widths[i] * halfWidths).rounded()), a = max(i - h, 0), b = min(i + h, n - 1)
                return (sum[b + 1] - sum[a]) / Double(b + 1 - a)
            }
        }
        let smooth = mean(counts, 0.5)
        let lowest = (0..<n).map { i in
            let h = Int((widths[i] * 1.5).rounded())
            return smooth[max(i - h, 0)...min(i + h, n - 1)].min() ?? 0
        }
        return mean(lowest, 1).map { max($0, 0.5) }
    }

    /// Named in every result's footer.
    package var label: String {
        String(format: "background: smooth curve on Kramers' law, one degree of freedom per %g line widths or %g %% of the energy", lineWidths, relativeWidth * 100)
    }
}

/// A quadratic penalty on the background's coefficients: rows that the solvers see as further data of value 0 and weight 1.
package nonisolated struct RoughnessPenalty: Sendable {
    /// One column per background column.
    package var curvature: ColumnMatrix
    /// The square root of the strength of each row, for unweighted least squares and for a fit weighted by counting statistics.
    package var unweighted: [Double]
    package var poisson: [Double]
    /// Coefficients near the background's level: where the solver starts, so it does not have to find every column one by one.
    package var start: [Double]

    /// The penalty rows under a design of `areas` other columns (which are 0 there).
    package func rows(poisson p: Bool, areas: Int) -> ColumnMatrix {
        let scaled = curvature.scalingRows(p ? poisson : unweighted)
        return ColumnMatrix(rows: scaled.rows, cols: areas + scaled.cols, data: [Double](repeating: 0, count: areas * scaled.rows) + scaled.data)
    }
}
