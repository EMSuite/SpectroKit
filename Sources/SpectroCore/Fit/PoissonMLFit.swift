//
//  PoissonMLFit.swift
//  Role: Poisson maximum likelihood on the same linear design as the least-squares fit, by
//        iteratively reweighted least squares (Fisher scoring) with non-negative line areas. It sits
//        under Expert; the cap and tolerance are recorded in every result.
//
//  The model is mu = D theta + offset (identity link), the data y_i ~ Poisson(mu_i). The score is
//  s_j = sum_i D_ij (y_i - mu_i) / mu_i and the expected information F_jk = sum_i D_ij D_ik / mu_i, so
//  one Fisher step is exactly the weighted least-squares solution with weights 1 / mu_i (Green 1984;
//  McCullagh & Nelder, Generalized Linear Models, section 2.5). Here that step is taken by
//  `LeastSquaresFit.solve` with `rowWeights`, so the line areas stay >= 0 (NNLS) and a free-sign
//  background stays free. The step is DAMPED, theta <- theta + alpha (theta_hat - theta) with alpha halved
//  from 1 until the deviance does not increase: the feasible set is convex, so every iterate is
//  feasible and the deviance is non-increasing by construction.
//
//  Deviance D = 2 sum [ y ln(y/mu) - (y - mu) ] (the y ln y term is 0 at y = 0). mu below `muFloor`
//  is clamped to it, in the weights and in D, so a channel the model has driven to zero cannot give an
//  infinite weight or an infinite deviance. The number of clamped channels is reported.
//
//  A quadratic penalty |P theta|^2 on the non-negative coefficients (a smooth background) is added to the deviance: rows of P below the
//  design, with data 0 and weight 1, make the same Fisher step the step of the penalised likelihood (Green and Silverman, Nonparametric
//  Regression and Generalized Linear Models, 1994, section 5.3). The reported deviance is the likelihood's, the history the sum's.
//
//  Convergence: relative decrease of D below `tolerance` or `maxIterations` reached.
//  The cap and tolerance are chosen by the session.
//

import Foundation

/// The iteration of the Poisson maximum-likelihood fit. Defaults (200, 1e-9, 1e-6) are the session's choice, recorded in every result.
public nonisolated struct IRLSSettings: Sendable, Equatable, Codable {
    /// The iteration cap. Default 200.
    public var maxIterations: Int = 200
    /// Stop when (D_old - D_new) / max(D_old, 1) falls below this. Default 1e-9.
    public var tolerance: Double = 1e-9
    /// mu is clamped below this (counts per channel). Default 1e-6.
    public var muFloor: Double = 1e-6
    public init(maxIterations: Int = 200, tolerance: Double = 1e-9, muFloor: Double = 1e-6) {
        self.maxIterations = maxIterations; self.tolerance = tolerance; self.muFloor = muFloor
    }
}

package nonisolated enum IRLSExit: String, Sendable {
    case converged = "converged"
    /// No deviance decrease in 40 halvings AND the Poisson score equations hold (KKT): a stationary point.
    case stationary = "stationary (no deviance decrease, KKT satisfied)"
    case capReached = "cap reached"
    /// No decrease but the KKT conditions are violated: the iteration is stuck, the result is not a maximum.
    case stalled = "stalled (no deviance decrease, KKT violated)"
    /// The data, the deviance or the answer is not finite (a NaN count), so there is no fit to report.
    case notFinite = "no answer (the data or the fit is not finite)"
}

package nonisolated enum PoissonMLFit {
    package static func label(_ s: IRLSSettings) -> String {
        "Poisson maximum likelihood (IRLS, cap \(s.maxIterations), tolerance \(s.tolerance))"
    }

    package struct Solution: Sendable {
        package var nonNegative: [Double]
        package var free: [Double]
        package var deviance: Double
        /// Deviance after each iteration, starting with the start point (index 0).
        package var devianceHistory: [Double]
        package var iterations: Int
        package var converged: Bool
        package var exit: IRLSExit
        /// Largest KKT violation |g_j| / sum|D_ij| (zero or active-bound sign violations count), at exit.
        package var kktResidual: Double
        package var clampedChannels: Int
    }

    /// Poisson deviance of `mu` against `y`, `mu` clamped at `floor`.
    package static func deviance(y: [Double], mu: [Double], floor: Double) -> Double {
        var d = 0.0
        for i in y.indices {
            let m = max(mu[i], floor)
            let yi = y[i]
            d += yi > 0 ? yi * log(yi / m) - (yi - m) : m
        }
        return 2 * d
    }

    /// What one channel adds to the deviance on average when the model is right and expects `mu` counts there: E[2 (y ln(y/mu) - (y - mu))], y Poisson.
    /// It is 1 only for many counts: 1.15 at one, 1.05 at five, 1.009 at twenty, and below 1 under half a count. Summed term by term; from 30 counts
    /// on 1 + 1/(6 mu) + 1/(6 mu^2), right to 2e-5.
    package static func expectedDeviance(_ mu: Double) -> Double {
        guard mu > 0, mu.isFinite else { return mu > 0 ? 1 : 0 }
        if mu >= 30 { return 1 + 1 / (6 * mu) + 1 / (6 * mu * mu) }
        var chance = exp(-mu), sum = 0.0, y = 0.0
        while y <= mu || chance * y > 1e-14 {
            y += 1; chance *= mu / y
            sum += 2 * chance * y * log(y / mu)
        }
        return sum
    }

    package static func solve(
        nonNegative n: ColumnMatrix, free f: ColumnMatrix = ColumnMatrix(rows: 0, cols: 0),
        y: [Double], offset: [Double]? = nil, settings: IRLSSettings = IRLSSettings(),
        start: [Double]? = nil, near: [Double]? = nil, penalty: ColumnMatrix? = nil
    ) -> Solution {
        let m = y.count
        let off = offset ?? [Double](repeating: 0, count: m)
        // A count or offset that is not a number: the deviance skips it (`y > 0` is false for NaN) and the fit would "converge" on
        // the rest, so it is no answer (SpectroKit#104).
        guard y.allSatisfy(\.isFinite), off.allSatisfy(\.isFinite) else {
            return Solution(nonNegative: [Double](repeating: .nan, count: n.cols), free: [Double](repeating: .nan, count: f.cols),
                            deviance: .nan, devianceHistory: [], iterations: 0, converged: false, exit: .notFinite,
                            kktResidual: .nan, clampedChannels: 0)
        }
        // The penalty's rows stand below the channels in every weighted solve: data of value 0 and weight 1.
        let below = penalty?.rows ?? 0, zeros = [Double](repeating: 0, count: below), ones = [Double](repeating: 1, count: below)
        let nAll = penalty.map { n.stacked(on: $0) } ?? n, fAll = below > 0 ? f.stacked(on: ColumnMatrix(rows: below, cols: f.cols)) : f
        func rough(_ x: [Double]) -> Double { penalty.map { $0.times(x).reduce(0) { $0 + $1 * $1 } } ?? 0 }
        let target = (0..<m).map { y[$0] - off[$0] } + zeros

        func mu(_ x: [Double], _ b: [Double]) -> [Double] {
            var v = n.times(x)
            if f.cols > 0 { let g = f.times(b); for i in 0..<m { v[i] += g[i] } }
            for i in 0..<m { v[i] += off[i] }
            return v
        }

        // Start: weighted LS with Neyman weights 1 / max(y, 1) (positive even where mu0 would not be).
        // `start` (a design without free columns): the areas to begin the iteration at. `near`: only where the first solve looks first.
        var cur = start.flatMap { $0.count == n.cols && f.cols == 0 && $0.allSatisfy(\.isFinite)
            ? LeastSquaresFit.Solution(nonNegative: $0, free: [], iterations: 0, converged: true) : nil } ?? LeastSquaresFit.solve(
            nonNegative: nAll, free: fAll, y: target, rowWeights: y.map { 1 / max($0, 1) } + ones, near: near, isCondensed: penalty != nil)
        var x = cur.nonNegative, b = cur.free
        var mus = mu(x, b)
        // What the iteration lowers: the deviance, plus the penalty when there is one.
        var dev = deviance(y: y, mu: mus, floor: settings.muFloor) + rough(x)
        var history = [dev]
        var iterations = 0, converged = false
        var exit = IRLSExit.capReached

        while iterations < settings.maxIterations {
            iterations += 1
            let w = mus.map { 1 / max($0, settings.muFloor) } + ones
            cur = LeastSquaresFit.solve(nonNegative: nAll, free: fAll, y: target, rowWeights: w, near: cur.nonNegative, isCondensed: penalty != nil)
            var alpha = 1.0
            var accepted = false
            var xNew = x, bNew = b, musNew = mus, devNew = dev
            for _ in 0..<40 {
                xNew = zip(x, cur.nonNegative).map { $0 + alpha * ($1 - $0) }
                bNew = zip(b, cur.free).map { $0 + alpha * ($1 - $0) }
                musNew = mu(xNew, bNew)
                devNew = deviance(y: y, mu: musNew, floor: settings.muFloor) + rough(xNew)
                if devNew <= dev { accepted = true; break }
                alpha /= 2
            }
            if !accepted { exit = .stationary; break }   // no decrease in 40 halvings: a stationary point if the score equations hold (checked below)
            let decrease = dev - devNew
            x = xNew; b = bNew; mus = musNew; dev = devNew
            history.append(dev)
            if decrease / max(dev, 1) < settings.tolerance { converged = true; exit = .converged; break }
        }
        let clamped = mus.reduce(0) { $0 + ($1 < settings.muFloor ? 1 : 0) }
        // KKT of the Poisson likelihood: g_j = sum_i D_ij (1 - y_i / mu_i) is 0 for a positive area and a free column,
        // and >= 0 where the area sits at 0.
        let wk = (0..<m).map { 1 - y[$0] / max(mus[$0], settings.muFloor) }
        var kkt = 0.0
        let bent = penalty.map { $0.times(x) }
        for j in 0..<n.cols {
            var g = 0.0, norm = 0.0
            for i in 0..<m { let d = n.data[j * m + i]; g += d * wk[i]; norm += abs(d) }
            if let penalty, let bent { for i in 0..<below { let d = penalty.data[j * below + i]; g += d * bent[i]; norm += abs(d * bent[i]) } }
            if norm == 0 { continue }
            kkt = max(kkt, x[j] > 0 ? abs(g) / norm : max(-g, 0) / norm)
        }
        for j in 0..<f.cols {
            var g = 0.0, norm = 0.0
            for i in 0..<m { let d = f.data[j * m + i]; g += d * wk[i]; norm += abs(d) }
            if norm > 0 { kkt = max(kkt, abs(g) / norm) }
        }
        if exit == .stationary, !(kkt <= 1e-5) { exit = .stalled }
        if !(dev.isFinite && x.allSatisfy(\.isFinite) && b.allSatisfy(\.isFinite)) { exit = .notFinite }
        converged = (exit == .converged || exit == .stationary)
        return Solution(nonNegative: x, free: b, deviance: penalty == nil ? dev : dev - rough(x), devianceHistory: history,
                        iterations: iterations, converged: converged, exit: exit, kktResidual: kkt, clampedChannels: clamped)
    }
}
