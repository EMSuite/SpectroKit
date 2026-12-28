//
//  EELSEdgeProposer.swift
//  Role: suggests which core-loss edges a spectrum shows (SpectroKit#87). exSpy and HyperSpy have no such function: they look a given energy up
//        (`EELSEdgeTable`), and the energy is found by eye. Here the onsets are found first, then looked up in the same table with the same
//        window. Nothing is fitted or changed by it; `validation: "none"`. What it is checked on: docs/parity.md.
//
//  1. Onsets. At every energy a power law is fitted to the counts just below (log-log least squares) and carried on above; the mean excess
//     there is divided by its uncertainty (the scatter below, and the extrapolation's). It has to hold for a long and for a half as long
//     background, which takes most bent backgrounds out. An onset is a local maximum of that number.
//  2. Names. Major edges listed within exSpy's 10 eV window (5 eV either side). An abrupt rise prefers an edge with a sharp peak or a step, a slow one an
//     edge listed as delayed. If the named onsets agree on an offset (an axis a few eV off), the rest is also looked up with it.
//  3. Everything else is held back with its reason, and a clear onset without a name asks for a look at the energy axis.
//

import Foundation
import SpectroCore

public nonisolated enum EELSEdgeProposerError: LocalizedError, Equatable, Sendable {
    case countsDoNotMatchAxis(counts: Int, channels: Int)
    case countsNotFinite

    public var errorDescription: String? {
        switch self {
        case .countsDoNotMatchAxis(let n, let c): "The spectrum has \(n) channels and its energy axis \(c)."
        case .countsNotFinite: "The spectrum has channels without a number."
        }
    }
}

/// A rise above the background: where, how clear, how high.
public nonisolated struct EELSOnset: Sendable, Equatable {
    public let energyEV: Double
    /// The mean excess just above the onset over its standard uncertainty.
    public let significance: Double
    /// The same excess as a fraction of the background under it.
    public let jump: Double
    /// The mean excess in the first 15 eV over that in the next 30 eV: above 0.8 the onset counts as abrupt. nil at the end of the axis.
    public let abruptness: Double?
}

/// An edge the spectrum seems to show. The element's leading edge names it: `edge` is Fe L3 where `label` says "Fe L2,3".
public nonisolated struct EELSEdgeProposal: Sendable, Equatable, Identifiable {
    public let edge: EELSEdge
    public let label: String
    public let onset: EELSOnset
    /// Other edges that fit the same onset, best first: the spectrum alone does not tell them apart by position.
    public let alternatives: [EELSEdge]
    /// One sentence for a tooltip.
    public let reason: String
    public var id: String { "\(edge.id)@\(onset.energyEV)" }
}

/// An onset that is not proposed, and why.
public nonisolated struct EELSHeldOnset: Sendable, Equatable {
    public let onset: EELSOnset
    public let reason: String
    /// Major edges listed near it, nearest first (up to 20 eV away).
    public let nearest: [EELSEdge]
}

public nonisolated struct EELSEdgeProposals: Sendable, Equatable {
    public let proposed: [EELSEdgeProposal]
    public let heldBack: [EELSHeldOnset]
    /// Median distance of the named onsets from the table (measured minus listed), in eV: the axis's offset and the chemical shifts together.
    public let offsetEV: Double?
    /// Set when a clear onset has no name: the energy axis may be off, and then the other names may be wrong too. To be shown with the proposals.
    public let calibrationWarning: String?
}

public nonisolated struct EELSEdgeProposer: Sendable {
    /// An onset is proposed from this significance on; weaker ones from `reportedSignificance` on are held back. On public spectra the fine
    /// structure above a strong edge reaches 8, and the weakest real edge has 14.
    public var significance = 10.0
    public var reportedSignificance = 5.0
    /// Rises smaller than this fraction of the background are not reported.
    public var minimumJump = 0.01
    /// How far an onset may lie from the listed energy (either side); at least one channel. exSpy's look-up width is twice this.
    public var toleranceEV = 5.0
    /// The same once the common offset is taken off.
    public var toleranceAfterOffsetEV = 4.0
    /// Below this the background of a core-loss spectrum is the plasmons' tail and no power law; Si L2,3 at 99 eV is the first edge above.
    public var minimumOnsetEV = 90.0
    /// Not proposed: noble gases other than Ar, and radioactive elements (the EDX proposer's list and He).
    public var excluded: Set<String> = ["He", "Ne", "Kr", "Xe", "Tc", "Pm", "Po", "At", "Rn", "Fr", "Ra", "Ac", "Th", "Pa", "U", "Np", "Pu", "Am"]

    public init() {}

    static let abruptFrom = 0.8

    /// The edges `counts` (one spectrum, or the sum of a region) seems to show. `axis` is in eV.
    public func propose(counts: [Double], axis: EnergyAxis) throws -> EELSEdgeProposals {
        guard counts.count == axis.size else { throw EELSEdgeProposerError.countsDoNotMatchAxis(counts: counts.count, channels: axis.size) }
        guard counts.allSatisfy(\.isFinite) else { throw EELSEdgeProposerError.countsNotFinite }
        let onsets = Self.onsets(counts: counts, axis: axis, from: minimumOnsetEV, significance: reportedSignificance, jump: minimumJump)
        return name(onsets, channelEV: axis.scale)
    }
}

// MARK: - 1. Onsets

extension EELSEdgeProposer {
    /// Background and signal lengths at an energy, in eV; at least 12 and 3 channels.
    static func windows(atEV e: Double, channelEV d: Double) -> (background: Double, signal: Double) {
        (max(min(max(0.1 * e, 20), 60), 12 * d), max(min(max(0.02 * e, 8), 15), 3 * d))
    }

    /// The power law under an onset at channel `i`: log counts = a + b log(E/E_i) over the background window, with what its extrapolation needs.
    struct Background {
        let a: Double, b: Double, scatter: Double, mean: Double
        let n: Double, meanU: Double, suu: Double

        /// nil where the window leaves the axis, holds fewer than 5 channels or a count that is not positive.
        init?(_ y: [Double], logE: [Double], logY: [Double], axis: EnergyAxis, onset i: Int, lengthEV: Double) {
            let d = axis.scale, gap = Int((max(3, d) / d - 1e-6).rounded(.up)), length = Int((lengthEV / d + 1e-6).rounded(.down))
            let last = i - gap, first = max(0, last - length)
            guard last - first + 1 >= 5, Double(last - first) >= 0.8 * Double(length) - 1 else { return nil }
            var su = 0.0, sv = 0.0
            for c in first ... last { guard y[c] > 0, logE[c].isFinite else { return nil }; su += logE[c] - logE[i]; sv += logY[c] }
            let n = Double(last - first + 1), mu = su / n, mv = sv / n
            var uu = 0.0, uv = 0.0
            for c in first ... last { let u = logE[c] - logE[i] - mu; uu += u * u; uv += u * (logY[c] - mv) }
            guard uu > 0 else { return nil }
            b = uv / uu; a = mv - b * mu
            var rr = 0.0, r1 = 0.0, my = 0.0
            for c in first ... last { let m = exp(a + b * (logE[c] - logE[i])), r = y[c] - m; rr += r * r; r1 += r; my += m }
            scatter = max((rr - r1 * r1 / n) / (n - 2), 0).squareRoot(); mean = my / n
            self.n = n; meanU = mu; suu = uu
        }

        func value(_ u: Double) -> Double { exp(a + b * u) }
        /// Relative standard deviation of the extrapolated power law at u = log(E/E_i).
        func relativeSigma(_ u: Double) -> Double { scatter / mean * (1 / n + (u - meanU) * (u - meanU) / suu).squareRoot() }
    }

    static func onsets(counts y: [Double], axis: EnergyAxis, from minimumEV: Double, significance: Double, jump: Double) -> [EELSOnset] {
        let n = axis.size, d = axis.scale
        let energy = (0 ..< n).map { axis.offset + d * Double($0) }
        let logE = energy.map { $0 > 0 ? log($0) : -.infinity }, logY = y.map { $0 > 0 ? log($0) : 0 }

        /// Significance and jump of the excess over one background.
        func excess(_ i: Int, _ lengthEV: Double, _ signalEV: Double) -> (z: Double, jump: Double)? {
            guard let f = Background(y, logE: logE, logY: logY, axis: axis, onset: i, lengthEV: lengthEV) else { return nil }
            let end = min(n, i + max(3, Int((signalEV / d - 1e-6).rounded(.up))))
            guard end - i >= 3 else { return nil }
            var over = 0.0, under = 0.0, mu = 0.0
            for c in i ..< end { let u = logE[c] - logE[i], m = f.value(u); over += y[c] - m; under += m; mu += u }
            let k = Double(end - i); over /= k; under /= k; mu /= k
            let sigma = (pow(under * f.relativeSigma(mu), 2) + f.scatter * f.scatter / k).squareRoot()
            // A noiseless spectrum scatters by rounding alone; keep the ratio finite.
            return (over / max(sigma, 1e-9 * under), over / under)
        }

        var z = [Double](repeating: -.infinity, count: n), jumps = z
        for i in 0 ..< n where energy[i] >= minimumEV {
            let w = windows(atEV: energy[i], channelEV: d)
            guard let long = excess(i, w.background, w.signal), let short = excess(i, w.background / 2, w.signal) else { continue }
            (z[i], jumps[i]) = long.z <= short.z ? long : short
        }
        let reach = max(1, Int((8 / d).rounded()))
        var out: [EELSOnset] = []
        for i in 0 ..< n where z[i] > significance && jumps[i] > jump {
            let near = max(0, i - reach) ... min(n - 1, i + reach)
            // On a tie the first channel is the onset.
            guard near.allSatisfy({ z[$0] < z[i] || ($0 >= i && z[$0] == z[i]) }) else { continue }
            var abruptness: Double? = nil
            if let f = Background(y, logE: logE, logY: logY, axis: axis, onset: i, lengthEV: windows(atEV: energy[i], channelEV: d).background) {
                func mean(_ from: Double, _ to: Double) -> Double? {
                    let lo = i + Int((from / d - 1e-6).rounded(.up)), hi = min(n, i + Int((to / d - 1e-6).rounded(.up)))
                    guard hi > lo else { return nil }
                    return (lo ..< hi).reduce(0) { $0 + y[$1] - f.value(logE[$1] - logE[i]) } / Double(hi - lo)
                }
                if let early = mean(0, 15), let late = mean(15, 45) { abruptness = late > 0 ? early / late : .infinity }
            }
            out.append(EELSOnset(energyEV: energy[i], significance: z[i], jump: jumps[i], abruptness: abruptness))
        }
        return out
    }
}

// MARK: - 2. Names

extension EELSEdgeProposer {
    /// The subshells of one element that make one edge: L2 and L3, M4 and M5, ... The lowest leads.
    struct Group: Sendable {
        let label: String
        let members: [EELSEdge]                                   // by energy
        var leader: EELSEdge { members[0] }
        /// CuO and other Cu(II) compounds have sharp white lines that the atlas's metal does not, so both shapes fit Cu L2,3.
        var fitsBothShapes: Bool { leader.element == "Cu" && leader.shell == "L3" }
        func fits(abrupt: Bool) -> Bool {
            if fitsBothShapes { return true }
            return switch leader.shape { case .sharpPeak, .abrupt: abrupt; case .delayed: !abrupt; case .notStated: true }
        }
    }

    static let groups: [Group] = {
        func pair(_ shell: String) -> String {
            switch shell {
            case "L2", "L3": "L2,3"
            case "M2", "M3", "N2", "N3", "O2", "O3": "\(shell.prefix(1))2,3"
            case "M4", "M5", "N4", "N5", "O4", "O5": "\(shell.prefix(1))4,5"
            case "N6", "N7": "N6,7"
            default: shell
            }
        }
        var order: [String] = [], members: [String: [EELSEdge]] = [:]
        for e in EELSEdgeTable.all {
            let label = "\(e.element) \(pair(e.shell))"
            if members[label] == nil { order.append(label) }
            members[label, default: []].append(e)
        }
        // On equal energies the higher subshell (L3, M5) leads, as it is the stronger one.
        return order.map { l in Group(label: l, members: members[l]!.sorted { $0.onsetEV != $1.onsetEV ? $0.onsetEV < $1.onsetEV : $0.shell > $1.shell }) }
    }()

    static func text(_ v: Double, _ digits: Int = 1) -> String {
        let s = String(format: "%.\(digits)f", v)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }

    func name(_ onsets: [EELSOnset], channelEV: Double) -> EELSEdgeProposals {
        let tolerance = max(toleranceEV, channelEV), after = max(toleranceAfterOffsetEV, channelEV)
        let pool = Self.groups.filter { !excluded.contains($0.leader.element) }
        let major = pool.filter { $0.leader.isMajor && $0.leader.onsetEV >= minimumOnsetEV - tolerance }
        func isAbrupt(_ o: EELSOnset) -> Bool { (o.abruptness ?? 1) > Self.abruptFrom }
        /// The foot of a much stronger edge: the signal window already reaches into it.
        func risesInto(_ o: EELSOnset) -> EELSOnset? { onsets.first { $0.energyEV > o.energyEV && $0.energyEV - o.energyEV <= 45 && $0.jump >= 4 * o.jump } }

        func matches(_ o: EELSOnset, offset: Double?) -> [(group: Group, fits: Bool, distance: Double)] {
            let abrupt = isAbrupt(o)
            return major.compactMap { g -> (group: Group, fits: Bool, distance: Double)? in
                let raw = o.energyEV - g.leader.onsetEV
                let shifted = offset.map { abs(raw - $0) } ?? .infinity
                guard abs(raw) <= tolerance || shifted <= after else { return nil }
                return (g, g.fits(abrupt: abrupt), offset == nil ? abs(raw) : shifted)
            }.sorted { (a: (group: Group, fits: Bool, distance: Double), b: (group: Group, fits: Bool, distance: Double)) -> Bool in
                if a.fits != b.fits { return a.fits }
                if a.distance != b.distance { return a.distance < b.distance }
                let za = QuantElementData.bySymbol[a.group.leader.element]?.z ?? 999, zb = QuantElementData.bySymbol[b.group.leader.element]?.z ?? 999
                return za < zb
            }
        }

        let clear = onsets.filter { $0.significance >= significance && risesInto($0) == nil }
        let residuals = clear.compactMap { o in matches(o, offset: nil).first { $0.fits }.map { o.energyEV - $0.group.leader.onsetEV } }.sorted()
        let offset: Double? = residuals.isEmpty ? nil : (residuals[(residuals.count - 1) / 2] + residuals[residuals.count / 2]) / 2

        var proposed: [(proposal: EELSEdgeProposal, group: Group)] = []
        var rest: [(onset: EELSOnset, reason: String?)] = []
        for o in onsets {
            if let next = risesInto(o) {
                rest.append((o, "It is the foot of the much stronger rise at \(Self.text(next.energyEV)) eV.")); continue
            }
            // A delayed edge climbs for tens of eV, steeper in the middle: its climb is no second edge.
            if let slow = proposed.last, !isAbrupt(slow.proposal.onset), !isAbrupt(o), o.energyEV - slow.proposal.onset.energyEV <= 45,
               o.significance < 0.5 * slow.proposal.onset.significance {
                rest.append((o, "It is part of the slow rise of \(slow.proposal.label).")); continue
            }
            let found = matches(o, offset: offset)
            guard let best = found.first else { rest.append((o, nil)); continue }
            let listed = Self.text(best.group.leader.onsetEV)
            let label = best.group.label, at = Self.text(o.energyEV)
            guard o.significance >= significance else {
                let got = Self.text(o.significance, 0), asked = Self.text(significance, 0)
                rest.append((o, "\(label) is listed at \(listed) eV, but the rise is weak: \(got) times its uncertainty, \(asked) are asked for."))
                continue
            }
            let percent = Self.text(100 * o.jump, o.jump < 0.1 ? 1 : 0)
            var reason = "The counts rise by \(percent) % over the background at \(at) eV; \(label) is listed at \(listed) eV."
            if let offset, abs(o.energyEV - best.group.leader.onsetEV) > tolerance {
                let side = offset < 0 ? "low" : "high"
                reason += " It fits because the other edges also lie \(Self.text(abs(offset))) eV too \(side)."
            }
            let others = found.dropFirst().map(\.group.label).joined(separator: ", ")
            if !others.isEmpty { reason += " Also possible: \(others)." }
            proposed.append((EELSEdgeProposal(edge: best.group.leader, label: best.group.label, onset: o,
                                              alternatives: found.dropFirst().map(\.group.leader), reason: reason), best.group))
        }

        // The rest is explained by what was named, by an edge that would need a partner, or not at all.
        var unnamed: [EELSOnset] = []
        let held = rest.map { o, reason -> EELSHeldOnset in
            let e = o.energyEV - (offset ?? 0)
            let nearest = major.map(\.leader).filter { abs($0.onsetEV - o.energyEV) <= 20 }.sorted { abs($0.onsetEV - o.energyEV) < abs($1.onsetEV - o.energyEV) }
            func held(_ why: String) -> EELSHeldOnset { EELSHeldOnset(onset: o, reason: why, nearest: nearest) }
            if let reason { return held(reason) }
            func near(_ m: EELSEdge) -> Bool { abs(m.onsetEV - o.energyEV) <= tolerance || abs(m.onsetEV - e) <= after }
            let elements = Set(proposed.map(\.group.leader.element))
            if let g = pool.first(where: { elements.contains($0.leader.element) && $0.members.contains(where: near) }) {
                return held("It belongs to \(g.label) of an element already suggested.")
            }
            if o.significance >= significance { unnamed.append(o) }
            if let g = major.first(where: { g in g.members.dropFirst().contains { $0.onsetEV - g.leader.onsetEV > tolerance && near($0) } }),
               let second = g.members.dropFirst().first(where: near) {
                let name = "\(second.element) \(second.shell)", lead = "\(g.leader.element) \(g.leader.shell), \(Self.text(g.leader.onsetEV)) eV"
                return held("\(name) is listed at \(Self.text(second.onsetEV)) eV, but there is no rise at \(lead), which has to come with it.")
            }
            if let g = pool.first(where: { !$0.leader.isMajor && near($0.leader) }) {
                return held("Only a minor edge is listed here: \(g.label), \(Self.text(g.leader.onsetEV)) eV.")
            }
            let none = "No major edge is listed within \(Self.text(tolerance)) eV"
            guard let n = nearest.first else { return held(none + ".") }
            return held(none + "; the nearest is \(n.element) \(n.shell), \(Self.text(n.onsetEV)) eV.")
        }
        var warning: String? = nil
        if let o = unnamed.max(by: { $0.significance < $1.significance }) {
            var nearest = ""
            if let n = major.map(\.leader).min(by: { abs($0.onsetEV - o.energyEV) < abs($1.onsetEV - o.energyEV) }), abs(n.onsetEV - o.energyEV) <= 40 {
                nearest = " (the nearest is \(n.element) \(n.shell), \(Self.text(n.onsetEV)) eV)"
            }
            warning = "The clear rise at \(Self.text(o.energyEV)) eV fits no edge\(nearest). "
                + "Check the energy axis on an edge you know before you accept any of the names."
        }
        return EELSEdgeProposals(proposed: proposed.map(\.proposal), heldBack: held, offsetEV: offset, calibrationWarning: warning)
    }
}
