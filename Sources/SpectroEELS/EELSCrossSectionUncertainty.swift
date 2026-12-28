//
//  EELSCrossSectionUncertainty.swift
//  Role: how far the computed cross sections themselves may be off, kept apart from the fit's error. `intensityStd` and `standardError` are the error of the
//        fit alone; a ratio of two elements or an at% also carries the error of two cross sections, which is often the larger one. The kit has not
//        measured it: the figures are the literature's, with their source, and where the literature gives no figure there is none here.
//

import Foundation

public nonisolated enum EELSCrossSectionUncertainty {
    /// Where the figures come from, for the line beside the result.
    ///
    /// They were given for the Hartree-Slater cross sections in common use. The kit computes its own from the dft oscillator strengths exSpy uses, for which no
    /// figure per shell was found; they are not shown to be better.
    public static let source = "A. J. Craven et al., Ultramicroscopy 170 (2016) 113, doi:10.1016/j.ultramic.2016.08.012, after R. F. Egerton: "
        + "about 5 % for K edges, 15 % for L edges, larger and without a figure for M edges"

    /// The relative 1 sigma to take for an edge's cross section: 0.05 for a K edge, 0.15 for an L edge, nil for every other (larger, but no figure is given).
    public static func relative(_ edge: CoreLossEdge) -> Double? {
        switch edge.family {
        case "K": 0.05
        case "L": 0.15
        default: nil
        }
    }

    /// The relative 1 sigma of an amount ratio of two edges from their cross sections alone: K to K 7 %, K to L 16 %, L to L 21 %.
    public static func relativeOfRatio(_ a: CoreLossEdge, _ b: CoreLossEdge) -> Double? {
        guard let ua = relative(a), let ub = relative(b) else { return nil }
        return (ua * ua + ub * ub).squareRoot()
    }

    /// The 1 sigma that the cross sections alone put on a composition, in the unit of `percent`: `percent[i]` is the at% or the wt% of the element quantified on
    /// `edges[i]`, all elements of the composition. First order, the cross sections taken as independent. nil where an element with a share stands on an edge
    /// without a figure, or the lists do not fit. To be shown beside the fit's error, not in place of it.
    public static func percentSigmas(percent: [Double], edges: [CoreLossEdge]) -> [Double]? {
        let total = percent.reduce(0, +)
        guard percent.count == edges.count, total > 0, percent.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        var weighted: [Double] = []           // f_j u_j
        for (p, edge) in zip(percent, edges) {
            if p == 0 { weighted.append(0); continue }
            guard let u = relative(edge) else { return nil }
            weighted.append(p / total * u)
        }
        return percent.indices.map { i in
            let f = percent[i] / total
            var variance = 0.0
            for (j, w) in weighted.enumerated() { variance += pow(w * ((i == j ? 1 : 0) - f), 2) }
            return total * variance.squareRoot()
        }
    }
}
