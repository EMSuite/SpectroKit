"""Sums the public EELS spectrum images the proposer is tested on into one spectrum each.

    python -I tools/eels-proposer/public_spectra.py DOWNLOADS     # hyperspy==2.4.0; DOWNLOADS holds the files named below

Writes Tests/SpectroEELSTests/Fixtures/eels-public-spectra.json: the summed counts of every probe position, rounded to
whole numbers, with the file's own energy axis (which is wrong in some of them: that is the point of testing them).
All are CC BY 4.0; the records are in the file and in NOTICE.
"""
import json
import sys
from pathlib import Path

import hyperspy.api as hs

ROOT = Path(__file__).resolve().parents[2]
FILES = [
    # name, Zenodo record, file, what the sample holds with an edge on the axis (from the record or its paper)
    ("LSMO on STO", 21632101, "LSMO_STO_linescan.hspy", ["Ti", "O", "Mn", "La"]),
    ("LSMO", 21632101, "LSMO_linescan.hspy", ["O", "Mn"]),
    ("SrTiO3", 8190744, "EELS_STO.dm3", ["Ti", "O"]),
    ("apatite with Fe", 8403583, "FigS4_apatite79221_F_Fe.dm4", ["Fe"]),
    ("apatite O K", 8403583, "Fig4_apatite79221_OKedge_vesicle.dm4", ["O"]),
    ("magnetite", 13913066, "Core_EELS_SI.dm3", ["O", "Fe"]),
    ("magnetite, Co shell", 13913066, "CS_Co_EELS_SI.dm3", ["O", "Fe", "Co"]),
    ("magnetite, Co shell 2", 13913066, "CS_Co2_EELS_SI.dm3", ["O", "Fe", "Co"]),
    ("magnetite, Ni shell", 13913066, "CS_Ni_EELS_SI.dm3", ["O", "Fe", "Ni"]),
    ("magnetite, Co and Ni shell", 13913066, "CS_Co+Ni_EELS_SI.dm3", ["O", "Fe", "Co", "Ni"]),
]
out = []
for name, record, file, holds in FILES:
    s = hs.load(str(Path(sys.argv[1]) / file))
    axis = s.axes_manager.signal_axes[0]
    total = s.data.reshape(-1, s.data.shape[-1]).astype(float).sum(0)
    out.append({"name": name, "doi": f"10.5281/zenodo.{record}", "file": file, "holds": holds, "offset": float(axis.offset),
                "scale": float(axis.scale), "counts": [int(round(v)) for v in total]})
(ROOT / "Tests/SpectroEELSTests/Fixtures/eels-public-spectra.json").write_text(json.dumps(out, separators=(",", ":")) + "\n")
