import Foundation
import Testing
import SpectroEELS

struct EELSCrossSectionUncertaintyTests {
    private let o = CoreLossEdge.oxygenK, c = CoreLossEdge.carbonK
    private func bundled(_ element: String, _ shell: String) throws -> CoreLossEdge { try #require(CoreLossEdge.bundled(element, shell)) }

    @Test func theFiguresAreTheSourcesAndThereIsNoneForM() throws {
        let fe = try bundled("Fe", "L3"), la = try bundled("La", "M5")
        #expect(EELSCrossSectionUncertainty.relative(o) == 0.05 && EELSCrossSectionUncertainty.relative(fe) == 0.15)
        #expect(EELSCrossSectionUncertainty.relative(la) == nil && EELSCrossSectionUncertainty.relativeOfRatio(la, o) == nil)
        #expect(abs(try #require(EELSCrossSectionUncertainty.relativeOfRatio(fe, o)) - 0.158114) < 1e-6)
        #expect(EELSCrossSectionUncertainty.source.contains("10.1016/j.ultramic.2016.08.012"))
        #expect(EELSCrossSectionUncertainty.percentSigmas(percent: [40, 60], edges: [la, o]) == nil)
        #expect(EELSCrossSectionUncertainty.percentSigmas(percent: [0, 100], edges: [la, o]) == [0, 0])
        #expect(EELSCrossSectionUncertainty.percentSigmas(percent: [0, 0], edges: [fe, o]) == nil)
        #expect(EELSCrossSectionUncertainty.percentSigmas(percent: [100], edges: [fe, o]) == nil)
    }

    /// Fe3O4 (Fe 42.86, O 57.14 at%) by hand: with two elements both sigmas are 100 f (1 - f) sqrt(0.05^2 + 0.15^2) = 3.872. Three elements against the
    /// derivative of the shares by each cross section, taken numerically.
    @Test func theCompositionsSigmaIsTheFirstOrderPropagation() throws {
        let fe = try bundled("Fe", "L3")
        let two = try #require(EELSCrossSectionUncertainty.percentSigmas(percent: [300.0 / 7, 400.0 / 7], edges: [fe, o]))
        #expect(abs(two[0] - 3.8722) < 1e-3 && abs(two[1] - 3.8722) < 1e-3, "\(two)")
        let percent = [20.0, 30, 50], edges = [fe, c, o]
        let three = try #require(EELSCrossSectionUncertainty.percentSigmas(percent: percent, edges: edges))
        for i in 0 ..< 3 {
            var variance = 0.0
            for j in 0 ..< 3 {
                func share(_ step: Double) -> Double {
                    var a = percent; a[j] *= 1 + step
                    return 100 * a[i] / a.reduce(0, +)
                }
                let u = try #require(EELSCrossSectionUncertainty.relative(edges[j]))
                variance += pow((share(1e-5) - share(-1e-5)) / 2e-5 * u, 2)
            }
            #expect(abs(three[i] / variance.squareRoot() - 1) < 1e-6, "\(i): \(three)")
        }
    }
}
