"""Writes the EELS edge table and its look-up pins from exSpy 0.3.2.

    python -I tools/eels-proposer/edge_table.py          # in an environment with exspy==0.3.2 and hyperspy==2.4.0

Writes Sources/SpectroEELS/EELSEdgeTableData.swift (every edge of exSpy's `elements` database in its order: energy,
Major or Minor, shape) and Tests/SpectroEELSTests/Fixtures/eels-edges-near-exspy.json (`get_edges_near_energy` as a
user calls it, with its defaults and with each option). Byte-identical on a second run.
"""
import json
from pathlib import Path

from exspy.material import elements
from exspy.utils.eels import get_edges_near_energy

ROOT = Path(__file__).resolve().parents[2]
database = elements.as_dictionary()

rows, count = [], 0
for element, info in database.items():
    if not isinstance(info, dict):
        continue
    edges = info.get("Atomic_properties", {}).get("Binding_energies") or {}
    entries = []
    for shell, edge in edges.items():
        if shell.endswith("a"):          # C K1a and K L1a: exSpy's look-up skips them
            continue
        peak = "sharp" in (edge.get("threshold") or "").lower()
        onset = (edge.get("edge") or "").lower()
        # p: sharp peak, a: abrupt onset, d: delayed maximum without a sharp peak, u: the atlas says nothing
        shape = "p" if peak else "a" if "abrupt" in onset else "d" if "delayed" in onset else "u"
        entries.append(f"{shell} {edge['onset_energy (eV)']:g} {'M' if edge['relevance'] == 'Major' else 'm'} {shape}")
    if entries:
        rows.append(f"{element}: " + "; ".join(entries))
        count += len(entries)

swift = f'''//
//  EELSEdgeTableData.swift
//  Role: the {count} edges of exSpy 0.3.2's element database (from the Gatan EELS atlas, eels.info/atlas), in its order. Written by
//        tools/eels-proposer/edge_table.py; do not edit. One line per element: shell, onset in eV, M(ajor) or m(inor), and the shape at the
//        onset (p sharp peak, a abrupt, d delayed maximum, u not stated).
//

enum EELSEdgeTableData {{
    static let count = {count}
    static let text = """
''' + "\n".join("        " + r for r in rows) + '''
        """
}
'''
(ROOT / "Sources/SpectroEELS/EELSEdgeTableData.swift").write_text(swift)

cases = []
for energy in (51, 99.5, 160, 284, 401, 456, 530, 532, 640, 708, 726, 779, 781, 855, 931, 1305, 1560, 1840, 2080, 3500):
    for kwargs in ({}, {"width": 40}, {"only_major": True, "width": 60}, {"order": "ascending", "width": 60}, {"order": "descending", "width": 60}, {"width": 0}):
        cases.append({"energy": energy, **kwargs, "edges": get_edges_near_energy(energy, **kwargs)})
(ROOT / "Tests/SpectroEELSTests/Fixtures/eels-edges-near-exspy.json").write_text(json.dumps(cases, separators=(",", ":")) + "\n")
print(count, "edges,", len(rows), "elements,", len(cases), "look-ups")
