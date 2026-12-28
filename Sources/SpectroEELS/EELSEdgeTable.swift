//
//  EELSEdgeTable.swift
//  Role: where every element's core-loss edges lie: exSpy 0.3.2's table (the Gatan EELS atlas) and its look-up by energy
//        (`exspy.utils.eels.get_edges_near_energy`), checked name for name against it.
//

import Foundation

/// One listed edge: an element's subshell, its onset, whether exSpy calls it major, and the shape the atlas gives its onset.
public nonisolated struct EELSEdge: Sendable, Equatable, Hashable, Identifiable {
    public enum Shape: String, Sendable {
        /// A sharp peak at the onset (the white lines of the 3d metals and the lanthanides).
        case sharpPeak
        /// A step (K and L1 edges).
        case abrupt
        /// No peak at the onset: the edge rises slowly to a maximum well above it.
        case delayed
        /// The atlas does not say.
        case notStated
    }

    public let element: String
    /// exSpy's name: "K", "L3", "L2,3", "M5", ...
    public let shell: String
    public let onsetEV: Double
    public let isMajor: Bool
    public let shape: Shape

    /// exSpy's name of the edge, e.g. "O_K", "Fe_L3".
    public var id: String { "\(element)_\(shell)" }

    /// The same edge with its cross section, where the kit ships one: what the EELS fits take. nil for N and O shells and the edges without a table.
    public var coreLossEdge: CoreLossEdge? { CoreLossEdge.bundled(element, shell == "K" ? "K1" : shell) }
}

public nonisolated enum EELSEdgeTable {
    /// Every edge, in exSpy's order.
    public static let all: [EELSEdge] = EELSEdgeTableData.text.split(separator: "\n").flatMap { line -> [EELSEdge] in
        let parts = line.split(separator: ":")
        let element = parts[0].trimmingCharacters(in: .whitespaces)
        return parts[1].split(separator: ";").map { entry in
            let f = entry.split(separator: " ")
            let shape: EELSEdge.Shape = switch f[3] { case "p": .sharpPeak; case "a": .abrupt; case "d": .delayed; default: .notStated }
            return EELSEdge(element: element, shell: String(f[0]), onsetEV: Double(f[1])!, isMajor: f[2] == "M", shape: shape)
        }
    }

    public enum Order: String, Sendable { case closest, ascending, descending }

    /// The edges listed within `width`/2 of `energyEV`: exSpy's `get_edges_near_energy` with its defaults (10 eV wide, closest first). Equal
    /// distances and energies keep the table's order, as Python's sort does (also for `.descending`).
    public static func edges(nearEV energyEV: Double, width: Double = 10, onlyMajor: Bool = false, order: Order = .closest) -> [EELSEdge] {
        guard energyEV.isFinite, width >= 0 else { return [] }
        let found = all.enumerated().filter { _, e in
            (!onlyMajor || e.isMajor) && energyEV - width / 2 <= e.onsetEV && e.onsetEV <= energyEV + width / 2
        }
        func key(_ e: EELSEdge) -> Double {
            switch order { case .closest: abs(e.onsetEV - energyEV); case .ascending: e.onsetEV; case .descending: -e.onsetEV }
        }
        return found.sorted { (key($0.element), $0.offset) < (key($1.element), $1.offset) }.map(\.element)
    }
}
