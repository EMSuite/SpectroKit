//
//  QuantElementData.swift
//  Role: Atomic weight and bulk density per element for the quantification code of both halves: EDS (weight <-> atomic conversion, the
//        Cliff-Lorimer mass thickness) and EELS (weight percent, `EELSQuantification.atomicMasses`). One table, so they cannot differ.
//
//  Values are eXSpy 7185a4d1 `material/elements_general_properties.json` (GPL-3.0,
//  upstream provenance "unknown" in its own metadata), Z = 1...95, copied so the
//  exSpy pins hold exactly. They are the older IUPAC weights (Al 26.9815386), not the 2013+ ones.
//  Density is nil where eXSpy stores "NaN" (At, Fr).
//

import Foundation

package nonisolated enum QuantElementData {
    package struct Entry: Sendable {
        package let z: Int
        package let symbol: String
        /// g/mol
        package let atomicWeight: Double
        /// g/cm^3
        package let density: Double?
    }

    private static let rows: [(Int, String, Double, Double?)] = [
        (1, "H", 1.00794, 8.99e-05),
        (2, "He", 4.002602, 0.0001785),
        (3, "Li", 6.939, 0.534),
        (4, "Be", 9.012182, 1.848),
        (5, "B", 10.811, 2.46),
        (6, "C", 12.0107, 2.26),
        (7, "N", 14.0067, 0.001251),
        (8, "O", 15.9994, 0.001429),
        (9, "F", 18.9984032, 0.001696),
        (10, "Ne", 20.1791, 0.0009),
        (11, "Na", 22.98976928, 0.968),
        (12, "Mg", 24.305, 1.738),
        (13, "Al", 26.9815386, 2.7),
        (14, "Si", 28.0855, 2.33),
        (15, "P", 30.973762, 1.823),
        (16, "S", 32.065, 1.96),
        (17, "Cl", 35.453, 0.003214),
        (18, "Ar", 39.948, 0.001784),
        (19, "K", 39.0983, 0.856),
        (20, "Ca", 40.078, 1.55),
        (21, "Sc", 44.955912, 2.985),
        (22, "Ti", 47.867, 4.507),
        (23, "V", 50.9415, 6.11),
        (24, "Cr", 51.9961, 7.14),
        (25, "Mn", 54.938045, 7.47),
        (26, "Fe", 55.845, 7.874),
        (27, "Co", 58.933195, 8.9),
        (28, "Ni", 58.6934, 8.908),
        (29, "Cu", 63.546, 8.92),
        (30, "Zn", 65.38, 7.14),
        (31, "Ga", 69.723, 5.904),
        (32, "Ge", 72.64, 5.323),
        (33, "As", 74.9216, 5.727),
        (34, "Se", 78.96, 4.819),
        (35, "Br", 79.904, 3.12),
        (36, "Kr", 83.798, 0.00375),
        (37, "Rb", 85.4678, 1.532),
        (38, "Sr", 87.62, 2.63),
        (39, "Y", 88.90585, 4.472),
        (40, "Zr", 91.224, 6.511),
        (41, "Nb", 92.90638, 8.57),
        (42, "Mo", 95.96, 10.28),
        (43, "Tc", 98.0, 11.5),
        (44, "Ru", 101.07, 12.37),
        (45, "Rh", 102.9055, 12.45),
        (46, "Pd", 106.42, 12.023),
        (47, "Ag", 107.8682, 10.49),
        (48, "Cd", 112.411, 8.65),
        (49, "In", 114.818, 7.31),
        (50, "Sn", 118.71, 7.31),
        (51, "Sb", 121.76, 6.697),
        (52, "Te", 127.6, 6.24),
        (53, "I", 126.90447, 4.94),
        (54, "Xe", 131.293, 0.0059),
        (55, "Cs", 132.9054519, 1.879),
        (56, "Ba", 137.327, 3.51),
        (57, "La", 138.90547, 6.146),
        (58, "Ce", 140.116, 6.689),
        (59, "Pr", 140.90765, 6.64),
        (60, "Nd", 144.242, 7.01),
        (61, "Pm", 145.0, 7.264),
        (62, "Sm", 150.36, 7.353),
        (63, "Eu", 151.964, 5.244),
        (64, "Gd", 157.25, 7.901),
        (65, "Tb", 158.92535, 8.219),
        (66, "Dy", 162.5, 8.551),
        (67, "Ho", 164.93032, 8.795),
        (68, "Er", 167.259, 9.066),
        (69, "Tm", 168.93421, 9.321),
        (70, "Yb", 173.054, 6.57),
        (71, "Lu", 174.9668, 9.841),
        (72, "Hf", 178.49, 13.31),
        (73, "Ta", 180.94788, 16.65),
        (74, "W", 183.84, 19.25),
        (75, "Re", 186.207, 21.02),
        (76, "Os", 190.23, 22.59),
        (77, "Ir", 192.217, 22.56),
        (78, "Pt", 195.084, 21.09),
        (79, "Au", 196.966569, 19.3),
        (80, "Hg", 200.59, 13.534),
        (81, "Tl", 204.3833, 11.85),
        (82, "Pb", 207.2, 11.34),
        (83, "Bi", 208.9804, 9.78),
        (84, "Po", 209.0, 9.196),
        (85, "At", 210.0, nil),
        (86, "Rn", 222.0, 0.00973),
        (87, "Fr", 223.0, nil),
        (88, "Ra", 226.0, 5.0),
        (89, "Ac", 227.0, 10.07),
        (90, "Th", 232.03806, 11.724),
        (91, "Pa", 231.03586, 15.37),
        (92, "U", 238.02891, 19.05),
        (93, "Np", 237.0, 19.38),
        (94, "Pu", 244.0, 19.82),
        (95, "Am", 243.0, 12.0),
    ]

    package static let bySymbol: [String: Entry] = {
        var d: [String: Entry] = [:]
        for r in rows { d[r.1] = Entry(z: r.0, symbol: r.1, atomicWeight: r.2, density: r.3) }
        return d
    }()

    package static func entry(_ symbol: String) -> Entry? { bySymbol[symbol] }
}
