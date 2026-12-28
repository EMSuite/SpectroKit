import Foundation

/// Where a reduced chi-squared stops being noise.
package nonisolated enum ChiSquaredChance {
    /// The reduced chi-squared that a right model passes once in 1000 times. `variance` is the variance of the whole sum: 2 per degree of freedom for Gaussian
    /// noise, 2 + 1/mu for a channel of Poisson counts with the mean mu. The sum is taken as a scaled chi-squared of that variance (Satterthwaite), its
    /// quantile after Wilson and Hilferty (PNAS 17 (1931) 684).
    package static func limit(degreesOfFreedom k: Double, variance: Double) -> Double {
        guard k > 0, variance > 0, variance.isFinite else { return .infinity }
        let h = 2 / (9 * (2 * k * k / variance))
        return pow(max(1 - h + 3.0902323 * h.squareRoot(), 0), 3)
    }
}
