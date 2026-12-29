//
//  ProposerWithoutAluminiumTests.swift
//  Role: the proposer's background is split at the Al K edge for every specimen (`FitPolicy.continuumEdges`). It stays that way on a
//        measurement, not for the edge's sake (SpectroKit#160; docs/parity.md, "The proposer's background"): of four backgrounds it
//        names the fewest wrong elements, also on specimens without Al. This test holds nine of those specimens.
//

import Foundation
import Testing
import SpectroTestSupport
import SpectroCore
@testable import SpectroEDX

struct ProposerWithoutAluminiumTests {

    /// One simulated pool of `tools/edx-sim/specimens_sim.py`.
    struct Specimen: Decodable, Sendable, CustomTestStringConvertible {
        var name: String
        var counts: [UInt64]
        var offset: Double
        var scale: Double
        var beam: Double
        var elements: [String]
        var testDescription: String { name }
    }

    static let specimens: [Specimen] = {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/eds-specimens-sim.json")
        return (try? JSONDecoder().decode([Specimen].self, from: Data(contentsOf: file))) ?? []
    }()

    @Test func theNineSpecimensAreThereAndNoneHoldsAluminium() {
        #expect(Self.specimens.count == 9 && Self.specimens.allSatisfy { !$0.elements.contains("Al") })
    }

    /// Steel, GaAs, SiC, SrTiO3, LiNbO3, Gd-doped CeO2, MoS2, apatite (films at 200 kV) and bulk Ni-Cr at 20 kV: Auto ID as the EDS room
    /// runs it proposes every element that is there and none that is not. Carbon is never proposed, only shown as possible.
    @Test(arguments: specimens) func autoIDNamesWhatIsThere(_ s: Specimen) throws {
        let axis = EnergyAxis(offset: s.offset, scale: s.scale, size: s.counts.count)
        var metadata = SpectrumImageMetadata(fileName: s.name, filePath: "", scanWidth: 1, scanHeight: 1, channelCount: axis.size,
                                             energyOffsetEV: s.offset * 1000, energyDispersionEV: s.scale * 1000)
        metadata.beamEnergyKeV = s.beam
        let found = try ElementProposer().proposeOnRefinedAxis(spectrum: s.counts, axis: axis, beamEnergy: s.beam, listed: [], metadata: metadata,
                                                               regionName: s.name, tables: DemoEDXPoolTests.tables)
        #expect(Set(found.result.proposed.map(\.element)) == Set(s.elements).subtracting(["C"]))
    }
}
