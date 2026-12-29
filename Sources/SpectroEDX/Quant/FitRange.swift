//
//  FitRange.swift
//  Role: WP3c, "the default fit range, not the continuum".
//        The Quantify fit's upper energy limit as one value with its provenance (`FitRangeChoice`, the footer's "fit range"
//        line), and the range-sensitivity statement (`FitRangeSensitivity`): when the axis runs past the default range, one
//        extra fit to the axis end, reported per quantified element as a named statement, never as a sigma term.
//
//  The default range is the same for either background (SpectroKit#156; a method recorded before it, version 1, keeps the
//  polynomial's whole axis so it replays as it ran): the polynomial, eXSpy's background and the default from
//  #156 to #60, stops at 20 keV too, and takes the range statement. On the 80 keV realistic-L synthetic (no Al) a sixth-order polynomial
//  over the whole axis read the planted Ti (3000 counts) as 0, and over 0.2-20 keV as 3594.5 (noise-free expected counts, exSpy's
//  line shapes, non-negative areas; a Python run for #159). eXSpy's whole-axis fit is a typed range (`QuantificationMethod.fitToKeV`),
//  as an eXSpy user crops with `isig` or `set_signal_range`.
//
//  Why a range and not a model change: with a complete element list the continuum (Kramers x Bernstein(9, 5), Al K split)
//  is unbiased on a weak line at every upper limit from 11 to 60 keV and biased only at the end of an 80 keV axis (Ti -8 %,
//  z -2.28 on the realistic-L synthetic, E1); the orders were measured on 20 keV axes (`Continuum.swift`). So the default
//  stops at 20 keV (`FitSettings.defaultUpperLimitKeV`) and the user may type a longer range under Expert.
//
//  The statement is a statement, not an uncertainty (the absorption AM/GM precedent): it says how far one other defensible
//  range moves each net, it is kept out of `SigmaTerms` and out of every shown sigma, and a model-uncertainty sigma
//  (list x range x estimator) is its own registration.
//
//  It runs with the unlisted-line check (WP3b F1), after each fit, in the same detached task (`SpectroscopyRoomController`):
//  the check's proposer and refit first, then this one refit; neither runs the other's work, and the proposer runs once.
//  The refit reuses the reported fit's axis refinement, so only the range differs; the element list is the reported fit's.
//

import Foundation
import SpectroCore

/// The fitted range as run: 0.2 keV to `toKeV`, and where `toKeV` came from.
public nonisolated struct FitRangeChoice: Sendable, Equatable {
    public enum Source: String, Sendable, Equatable {
        /// The default 20 keV limit, below the axis end and the beam energy.
        case defaultLimit
        /// The default reached the axis end or the beam energy before 20 keV (every fixture axis ends at 19.997-20.03 keV).
        case defaultReach
        /// eXSpy's whole-range polynomial keeps the whole axis, as eXSpy fits it: only for a method recorded before SpectroKit#156
        /// (version 1) with the polynomial and no typed range, so it replays as it ran. A version 2 method's polynomial takes the
        /// default range; type the axis end for the whole axis.
        case polynomialWholeRange
        /// Typed under Expert (`QuantificationMethod.fitToKeV`), possibly clamped to the axis end or the beam energy.
        case typed
    }

    package var fromKeV: Double
    public var toKeV: Double
    package var source: Source
    /// The FILE's axis end (what the footer names) and the beam energy.
    package var axisEndKeV: Double
    package var beamEnergyKeV: Double
    /// The beam energy, or the part of it the background allows.
    package var beamReachKeV: Double
    /// How far this fit can reach: min(the used axis end, `beamReachKeV`). The used axis is the refined one unless locked.
    package var reachKeV: Double
    /// The typed value as typed (it may exceed the reach); nil unless `source == .typed`.
    package var typedKeV: Double?

    /// The default is decided on the FILE axis: when min(file axis end, beam) is at most `FitSettings.defaultUpperLimitKeV`, the
    /// fit runs to the used axis end exactly as before WP3c (so a 19.997 keV file whose refined axis ends at 20.002 keV fits the
    /// same channels as it always did); past it, the fit stops at 20 keV. Deciding on the refined axis instead put a 20.002 keV
    /// refined end "past the default" and ran a second fit on every 20 keV file (P3.log, lane C, refuted and fixed).
    public init(method: QuantificationMethod, fileAxis: EnergyAxis, usedAxis: EnergyAxis, beamEnergy: Double,
                policy: FitPolicy = .default) {
        fromKeV = policy.fitFromKeV
        axisEndKeV = fileAxis.highValue
        beamEnergyKeV = beamEnergy
        // The smooth curve needs its end below the beam energy (`FlexibleContinuum.highestFractionOfBeam`).
        let beamReach = method.background == .flexible ? beamEnergy * FlexibleContinuum.highestFractionOfBeam : beamEnergy
        beamReachKeV = beamReach
        let reach = min(usedAxis.highValue, beamReach)
        reachKeV = reach
        if let t = method.fitToKeV {
            typedKeV = t; toKeV = min(t, reach); source = .typed
        } else if method.background == .wholeRangePolynomial6, method.version < 2 {
            toKeV = reach; source = .polynomialWholeRange   // recorded before #156: the whole axis, as it ran
        } else if FitSettings.defaultFitTo(axis: fileAxis, beamEnergy: beamEnergy, upperLimitKeV: policy.defaultUpperLimitKeV)
                    < min(fileAxis.highValue, beamReach),
                  policy.defaultUpperLimitKeV < reach {
            toKeV = policy.defaultUpperLimitKeV; source = .defaultLimit
        } else {
            toKeV = reach; source = .defaultReach
        }
    }

    private static func keV(_ v: Double) -> String { String(format: "%g", v) }
    /// Four significant digits for the reach (79.97, 20.03): the exact value is in the axis readout.
    static func shortKeV(_ v: Double) -> String { String(format: "%.4g", v) }

    /// "0.2–20 keV"
    package var rangeText: String { "\(Self.keV(fromKeV))\u{2013}\(Self.keV(toKeV)) keV" }

    /// The reach in words: "axis to 80 keV" or "beam energy 30 keV".
    private var reachText: String {
        axisEndKeV <= beamReachKeV ? "axis to \(Self.shortKeV(axisEndKeV)) keV" : beamText
    }

    /// "beam energy 30 keV", with the part of it a smooth background keeps to.
    private var beamText: String {
        beamReachKeV < beamEnergyKeV ? String(format: "%g %% of the beam energy", (beamReachKeV / beamEnergyKeV * 100).rounded())
            : "beam energy \(Self.shortKeV(beamEnergyKeV)) keV"
    }

    /// The footer's line, e.g. "fit range 0.2–20 keV (default; axis to 79.97 keV)".
    package var footerText: String {
        let why: String
        switch source {
        case .defaultLimit: why = "default; \(reachText)"
        case .defaultReach: why = axisEndKeV <= beamReachKeV ? "default; the axis end" : beamReachKeV < beamEnergyKeV ? "default; \(beamText)" : "default; the beam energy"
        case .polynomialWholeRange: why = "whole range, eXSpy parity"
        case .typed:
            let t = typedKeV ?? toKeV
            why = t > toKeV ? "typed \(Self.shortKeV(t)) keV, clamped: \(reachText)" : "typed; \(reachText)"
        }
        return "fit range \(rangeText) (\(why))"
    }
}

/// What a fit to the axis end does to each quantified net (WP3c). Kept out of every sigma.
public nonisolated struct FitRangeSensitivity: Sendable, Equatable {
    package struct Move: Sendable, Equatable {
        package var element: String
        package var group: String
        /// The reported (default-range) net and its reported sigma; the net of the fit to `alternativeToKeV`.
        package var before: Double
        package var sigma: Double
        package var after: Double

        /// (after - before) / before; nil when the reported net is 0 (held at the bound).
        package var relative: Double? { before > 0 ? (after - before) / before : nil }
        package var inSigma: Double? { sigma > 0 ? (after - before) / sigma : nil }
    }

    package var alternativeToKeV: Double
    package var moves: [Move]
    /// Why the extra fit could not run; nothing else is said then.
    package var failure: String?

    package init(alternativeToKeV: Double, moves: [Move], failure: String? = nil) {
        self.alternativeToKeV = alternativeToKeV; self.moves = moves; self.failure = failure
    }

    /// The footer's line: "range sensitivity (not in σ): if fitted to 80 keV, Ti −9.3 % (−2.7 σ), Si +0.1 % (+0.6 σ)".
    package var line: String {
        let to = FitRangeChoice.shortKeV(alternativeToKeV)
        if let failure { return "range sensitivity: the fit to \(to) keV could not run (\(failure))" }
        let parts = moves.map { m -> String in
            let s = m.inSigma.map { String(format: " (%+.1f \u{03C3})", $0) } ?? ""
            if let r = m.relative { return String(format: "%@ %+.1f %%", m.element, 100 * r) + s }
            return String(format: "%@ %+.0f counts", m.element, m.after - m.before) + s
        }
        return "range sensitivity (not in \u{03C3}): if fitted to \(to) keV, " + parts.joined(separator: ", ")
    }
}

public nonisolated enum FitRangeSensitivityCheck {

    /// The range of the one extra fit, or nil when no statement applies: a typed range (the user chose it), or a default that
    /// already reaches the axis end or the beam energy (every axis ending at or below 20 keV: no second fit runs). The same for
    /// either background (SpectroKit#156).
    ///
    /// `requested` (default nil: the whole reach, the axis end or the beam energy) names another upper end, keV, clamped to the reach;
    /// nil is returned when it does not lie above the fit already reported.
    package static func alternative(for q: PooledQuantification, requested: Double? = nil) -> Double? {
        guard q.fitRange.source == .defaultLimit else { return nil }
        guard let requested else { return q.fitRange.reachKeV }
        let to = min(requested, q.fitRange.reachKeV)
        return to > q.fitRange.toKeV ? to : nil
    }

    /// The extra fit: `input` is the reported fit's input, `q` its result. Nil when `alternative` is nil. No tables: only nets
    /// are read. The refit reuses `q`'s axis refinement, as the unlisted-line check's refit does.
    public static func run(input: PooledQuantificationInput, quantification q: PooledQuantification,
                            alternativeToKeV: Double? = nil) -> FitRangeSensitivity? {
        // The closure never answers true, so the throwing core cannot throw.
        try! run(input: input, quantification: q, alternativeToKeV: alternativeToKeV, cancelled: { false }, progress: nil)
    }

    /// The same extra fit, cancellable: `SpectroCancelled` is thrown (never folded into `failure`),
    /// nothing is returned. `progress` is monotone in 0...1 and ends at 1.
    public static func run(input: PooledQuantificationInput, quantification q: PooledQuantification,
                            alternativeToKeV: Double? = nil,
                            cancelled: @Sendable () -> Bool = SpectroCancellation.task,
                            progress: (@Sendable (Double) -> Void)? = nil) throws -> FitRangeSensitivity? {
        try SpectroCancellation.check(cancelled)
        progress?(0)
        guard let to = alternative(for: q, requested: alternativeToKeV) else { progress?(1); return nil }
        var refit = input
        refit.method.fitToKeV = to
        refit.refinement = q.refinement
        refit = PooledQuantifier.pinningReportedChoices(refit, as: q)   // the reported fit's sum-peak decision and dead layer, not new ones
        let after: PooledQuantification
        do { after = try PooledQuantifier.run(refit, tables: nil, cancelled: cancelled, progress: progress.map { p in { @Sendable f in p(f * 0.95) } }) }
        catch let c as SpectroCancelled { throw c }
        catch {
            progress?(1)
            return FitRangeSensitivity(alternativeToKeV: to, moves: [],
                                       failure: (error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
        var moves: [FitRangeSensitivity.Move] = []
        for row in q.rows where row.failure == nil {
            guard let new = after.rows.first(where: { $0.element == row.element && $0.failure == nil }) else { continue }
            moves.append(.init(element: row.element, group: row.groupID, before: row.net, sigma: row.sigma / row.misfitFactor /* counting only */, after: new.net))
        }
        progress?(1)
        return FitRangeSensitivity(alternativeToKeV: to, moves: moves)
    }

    /// The result with the statement attached and its line added to the footer (and so to the export's `#` lines).
    public static func attaching(_ q: PooledQuantification, _ s: FitRangeSensitivity) -> PooledQuantification {
        var out = q
        out.rangeSensitivity = s
        out.footerLines.removeAll { $0.hasPrefix("range sensitivity") }
        // After the "fit range" line, which it qualifies.
        let at = (out.footerLines.firstIndex { $0.hasPrefix("fit range") }).map { $0 + 1 } ?? out.footerLines.count
        out.footerLines.insert(s.line, at: at)
        return out
    }
}
