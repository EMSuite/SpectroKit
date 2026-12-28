//
//  EELSEdgeProposerTests.swift
//  Role: the edge table and its look-up equal exSpy's; the proposer finds planted edges, stays silent on a bare background, and names what ten
//        public spectrum images hold, or says that it cannot (SpectroKit#87).
//

import Foundation
import Testing
import SpectroCore
import SpectroTestSupport
@testable import SpectroEELS

struct EELSEdgeProposerTests {

    // MARK: - The table, against exSpy

    private struct LookUp: Decodable {
        let energy: Double, width: Double?, only_major: Bool?, order: String?, edges: [String]
    }

    @Test func theLookUpEqualsExSpy() throws {
        #expect(EELSEdgeTable.all.count == EELSEdgeTableData.count)
        #expect(Set(EELSEdgeTable.all.map(\.id)).count == EELSEdgeTableData.count)
        let cases = try EELSFixtures.decode([LookUp].self, "eels-edges-near-exspy.json")
        #expect(cases.count == 120)
        for c in cases {
            let got = EELSEdgeTable.edges(nearEV: c.energy, width: c.width ?? 10, onlyMajor: c.only_major ?? false,
                                          order: EELSEdgeTable.Order(rawValue: c.order ?? "closest")!)
            #expect(got.map(\.id) == c.edges, "\(c)")
        }
    }

    /// "Edge onsets come from the same edge table the EELS quantification uses": every edge the fits can take is listed at the same energy.
    @Test func theTableAgreesWithTheEdgesTheFitsUse() {
        let listed = EELSEdgeTable.all.compactMap { e in e.coreLossEdge.map { (e, $0) } }
        #expect(listed.count == CoreLossEdge.bundled.count)
        for (e, fit) in listed { #expect(e.onsetEV == fit.onsetEV, "\(e.id)") }
    }

    // MARK: - Planted spectra

    /// A power law with one edge of the kit's own cross section on it, `jump` times the background high (mean of the first 10 eV after a 2 eV
    /// wide rise), with counting noise.
    private static func planted(_ edge: CoreLossEdge, whiteLine: Bool, jump: Double, seed: UInt64) throws -> (counts: [Double], axis: EnergyAxis) {
        let scale = 0.5, offset = max(20, (edge.onsetEV - 150).rounded()), axis = EnergyAxis(offset: offset, scale: scale, size: 700)
        let energies = (0 ..< axis.size).map { offset + scale * Double($0) }
        let table = try #require(GOSTable.bundled(edge))
        let section = try #require(EdgeCrossSection(table: table, beamEnergyKeV: 200, convergenceMrad: 10, collectionMrad: 40))
        var shape = section.differential(energies)
        let peak = shape.max()!
        if whiteLine {      // a sharp peak on the step, as the atlas lists it
            for (c, e) in energies.enumerated() where e >= edge.onsetEV { shape[c] += 3 * peak * exp(-pow((e - edge.onsetEV - 3) / 2.5, 2)) }
        }
        let background = energies.map { 1e5 * pow($0 / edge.onsetEV, -3) }
        let first = energies.indices.filter { energies[$0] >= edge.onsetEV && energies[$0] < edge.onsetEV + 10 }
        let unit = first.reduce(0) { $0 + shape[$1] } / Double(first.count)
        var random = Xoshiro256StarStar(seed: seed)
        let height: Double = jump * 1e5 / unit
        return (zip(background, shape).map { (b: Double, s: Double) -> Double in random.poisson(b + height * s) }, axis)
    }

    /// Every major edge from 90 to 3500 eV the kit has a cross section of is suggested at a tenth of the background, within 3 eV of its onset,
    /// first or among the alternatives of that onset; nothing else is suggested.
    @Test func everyPlantedMajorEdgeIsSuggested() throws {
        var tried = 0, first = 0, wrong: [String] = []
        for (i, group) in EELSEdgeProposer.groups.enumerated() {
            let e = group.leader
            guard e.isMajor, (100 ... 3500).contains(e.onsetEV), !EELSEdgeProposer().excluded.contains(e.element), let edge = e.coreLossEdge else { continue }
            tried += 1
            let (counts, axis) = try Self.planted(edge, whiteLine: e.shape == .sharpPeak, jump: 0.1, seed: UInt64(i))
            let r = try EELSEdgeProposer().propose(counts: counts, axis: axis)
            if r.proposed.first?.edge == e { first += 1 }
            let found = r.proposed.first { $0.edge == e || $0.alternatives.contains(e) }
            if found == nil || abs(found!.onset.energyEV - e.onsetEV) > 3 || r.proposed.count > 1 {
                wrong.append("\(group.label) \(e.onsetEV): \(r.proposed.map { "\($0.label) at \($0.onset.energyEV) z \(Int($0.onset.significance)) q \($0.onset.abruptness ?? -1)" }) held \(r.heldBack.map { "\($0.onset.energyEV) \($0.reason)" })")
            }
        }
        print("planted major edges: \(tried), named first: \(first), not found: \(wrong.count)")
        #expect(tried > 60)
        #expect(wrong.isEmpty, "\(wrong.joined(separator: "\n"))")
    }

    /// A bare power law with counting noise shows no onset at any slope, dose or channel width (200 spectra).
    @Test func aBareBackgroundShowsNothing() throws {
        var random = Xoshiro256StarStar(seed: 87)
        for k in 0 ..< 200 {
            let scale = [0.1, 0.25, 0.5, 1][k % 4], offset = [100.0, 200, 400][k % 3], axis = EnergyAxis(offset: offset, scale: scale, size: 800)
            let r = 2.2 + 1.8 * random.uniform(), dose = pow(10, 3 + Double(k % 5))
            let counts = (0 ..< axis.size).map { (c: Int) -> Double in
                let e: Double = offset + scale * Double(c)
                return random.poisson(dose * pow(e / offset, -r))
            }
            let result = try EELSEdgeProposer().propose(counts: counts, axis: axis)
            #expect(result.proposed.isEmpty && result.heldBack.isEmpty && result.calibrationWarning == nil, "\(k): \(result)")
        }
    }

    // MARK: - Public data

    private struct Public: Decodable { let name: String, holds: [String], offset: Double, scale: Double, counts: [Double] }

    private static func run() throws -> [String: EELSEdgeProposals] {
        Dictionary(uniqueKeysWithValues: try EELSFixtures.decode([Public].self, "eels-public-spectra.json").map {
            ($0.name, try EELSEdgeProposer().propose(counts: $0.counts, axis: EnergyAxis(offset: $0.offset, scale: $0.scale, size: $0.counts.count)))
        })
    }

    /// Where the axis is right to a few eV, what is suggested first is what the sample holds, and nothing else.
    @Test func publicSpectraAreNamedRight() throws {
        let all = try Self.run()
        for (name, labels) in [("LSMO on STO", ["Ti L2,3", "O K", "Mn L2,3", "La M4,5"]), ("LSMO", ["O K", "Mn L2,3"]), ("SrTiO3", ["Ti L2,3", "O K"]),
                               ("apatite with Fe", ["Fe L2,3"]), ("apatite O K", ["O K"]), ("magnetite, Co shell", ["O K", "Fe L2,3"])] {
            let r = try #require(all[name])
            #expect(r.proposed.map(\.label) == labels, "\(name): \(r)")
            #expect(r.calibrationWarning == nil, "\(name): \(r.calibrationWarning ?? "")")
        }
    }

    /// Four of the magnetite files have an axis whose error grows to 20 eV and more (Fe L3, 708 eV, lies at 715 to 732 eV), so names from the
    /// position alone are wrong there (Cs for Fe). Each of them carries the warning.
    @Test func anAxisThatIsFarOffIsWarnedAbout() throws {
        let all = try Self.run()
        for name in ["magnetite", "magnetite, Co shell 2", "magnetite, Ni shell", "magnetite, Co and Ni shell"] {
            let r = try #require(all[name])
            #expect(r.calibrationWarning?.contains("Check the energy axis") == true, "\(name): \(r)")
            #expect(!r.proposed.contains { $0.label == "Fe L2,3" })
        }
        #expect(all["magnetite"]?.proposed.map(\.label) == ["Cs M4,5"])
    }

    // MARK: - Reasons and refusals

    @Test func whatIsHeldBackSaysWhy() throws {
        let p = EELSEdgeProposer()
        func onset(_ e: Double, z: Double = 50, jump: Double = 0.3, q: Double = 1.5) -> EELSOnset { EELSOnset(energyEV: e, significance: z, jump: jump, abruptness: q) }
        // Fe L2 without Fe L3 is no iron.
        let second = p.name([onset(721)], channelEV: 0.5)
        #expect(second.proposed.map(\.label) == ["Cs M4,5"])                                    // 726 is 5 eV away
        let alone = p.name([onset(719)], channelEV: 0.5)
        #expect(alone.proposed.isEmpty && alone.heldBack[0].reason.contains("Fe L2") && alone.calibrationWarning != nil)
        // A weak rise is named and not suggested.
        let weak = p.name([onset(532, z: 7)], channelEV: 0.5)
        #expect(weak.proposed.isEmpty && weak.heldBack[0].reason.contains("O K") && weak.heldBack[0].reason.contains("weak") && weak.calibrationWarning == nil)
        // Fe L1 above Fe L2,3 belongs to it.
        let minor = p.name([onset(708), onset(846, z: 12)], channelEV: 0.5)
        #expect(minor.proposed.map(\.label) == ["Fe L2,3"] && minor.heldBack[0].reason.contains("already suggested") && minor.calibrationWarning == nil)
        // Ba M4,5 (781) and Co L2,3 (779) fit the same rise: both are named.
        let twins = p.name([onset(779.5)], channelEV: 0.5)
        #expect(twins.proposed[0].label == "Co L2,3" && twins.proposed[0].alternatives.map(\.id) == ["Ba_M5"] && twins.proposed[0].reason.contains("Ba M4,5"))
        // O K and Sb M4,5 lie 4 eV apart; the slow rise is antimony's.
        #expect(p.name([onset(530)], channelEV: 0.5).proposed[0].label == "O K")
        #expect(p.name([onset(530, q: 0.4)], channelEV: 0.5).proposed[0].label == "Sb M4,5")
        // The climb of Rh M4,5 is no Pd; an abrupt rise there is looked at for itself.
        let climb = p.name([onset(310.5, z: 53, q: 0.2), onset(334, z: 19, q: 0.4)], channelEV: 0.5)
        #expect(climb.proposed.map(\.label) == ["Rh M4,5"] && climb.heldBack[0].reason.contains("slow rise of Rh M4,5"))
    }

    @Test func badInputIsRefusedOrQuiet() throws {
        let p = EELSEdgeProposer(), axis = EnergyAxis(offset: 400, scale: 0.5, size: 600)
        #expect(throws: EELSEdgeProposerError.countsDoNotMatchAxis(counts: 3, channels: 600)) { try p.propose(counts: [1, 2, 3], axis: axis) }
        #expect(throws: EELSEdgeProposerError.countsNotFinite) { try p.propose(counts: [Double](repeating: .nan, count: 600), axis: axis) }
        for flat in [0.0, -5, 7] {
            #expect(try p.propose(counts: [Double](repeating: flat, count: 600), axis: axis).proposed.isEmpty)
        }
        #expect(try p.propose(counts: [1, 2, 3], axis: EnergyAxis(offset: -10, scale: 0.05, size: 3)).proposed.isEmpty)
    }
}
