"""Simulated spectra of 46 specimens, most of them without aluminium, for the choice of the element proposer's background (SpectroKit#160).

Thin films at 200 kV and bulk specimens at 10 to 20 kV: Kramers' continuum and the characteristic lines, both absorbed in the specimen and
in the detector's window, dead layer and silicon; escape peaks, a low-energy tail, a Cu grid under the films, a small error of the energy
axis; Poisson noise from a seed made of the name and the total. The line energies and weights are exSpy's, the absorption table is
SpectroEDX's own. The cross sections (a rough 1/(B E) law) and the yields give peaks of a believable size, not a quantitative standard.

    python -I -B tools/edx-sim/specimens_sim.py Tests/SpectroEDXTests/Fixtures/eds-specimens-sim.json   # the nine of the test
    python -I -B tools/edx-sim/specimens_sim.py --all all.json                                          # all 46 at 1e5, 1e6 and 1e7 counts

Needs exSpy 0.3.2, NumPy and SciPy (`tools/reference/setup.sh`).
"""
import hashlib
import json
import logging
import os
import sys
import warnings

warnings.filterwarnings("ignore")
logging.disable(50)
import numpy as np  # noqa: E402
from scipy.special import erfc  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from exspy._misc.elements import elements as DB  # noqa: E402
import forward  # noqa: E402

MAC = forward.load_mac(os.path.join(HERE, "../../Sources/SpectroEDX/Resources/Spectroscopy/FFastMAC.csv"))
Z = {e: DB[e]["General_properties"]["Z"] for e in DB if "General_properties" in DB[e]}
WEIGHT = {e: DB[e]["General_properties"]["atomic_weight"] for e in Z}
FWHM = 2 * np.sqrt(2 * np.log(2))

# name: (atom fractions, density g/cm3, film thickness nm or 0 for bulk, beam keV)
SPECIMENS = {
    "steel316": (dict(Fe=0.66, Cr=0.18, Ni=0.115, Mo=0.014, Mn=0.017, Si=0.014), 7.9, 100, 200),
    "ti64": (dict(Ti=0.86, Al=0.1, V=0.04), 4.4, 120, 200),
    "gaas": (dict(Ga=0.5, As=0.5), 5.3, 80, 200),
    "algaas": (dict(Ga=0.35, Al=0.15, As=0.5), 4.9, 80, 200),
    "gan": (dict(Ga=0.45, In=0.05, N=0.5), 6.2, 80, 200),
    "sio2": (dict(Si=1 / 3, O=2 / 3), 2.2, 150, 200),
    "si": (dict(Si=0.98, O=0.02), 2.33, 200, 200),
    "sic": (dict(Si=0.5, C=0.5), 3.2, 100, 200),
    "tio2": (dict(Ti=1 / 3, O=2 / 3), 4.2, 100, 200),
    "srtio3": (dict(Sr=0.2, Ti=0.2, O=0.6), 5.1, 80, 200),
    "linbo3": (dict(Nb=0.25, O=0.75), 4.6, 80, 200),
    "mgo": (dict(Mg=0.5, O=0.5), 3.58, 150, 200),
    "nio": (dict(Ni=0.5, O=0.5), 6.7, 60, 200),
    "apatite": (dict(Ca=5 / 21, P=3 / 21, O=13 / 21), 3.2, 150, 200),
    "fe3o4": (dict(Fe=3 / 7, O=4 / 7), 5.2, 100, 200),
    "ceo2": (dict(Ce=0.3, Gd=0.033, O=0.667), 7.2, 80, 200),
    "ysz": (dict(Zr=0.3, Y=0.05, O=0.65), 6, 80, 200),
    "pzt": (dict(Pb=0.2, Zr=0.1, Ti=0.1, O=0.6), 7.6, 60, 200),
    "cspbi3": (dict(Cs=0.2, Pb=0.2, I=0.6), 5, 80, 200),
    "mos2": (dict(Mo=1 / 3, S=2 / 3), 5, 40, 200),
    "wcco": (dict(W=0.4, C=0.4, Co=0.2), 14.5, 50, 200),
    "superalloy": (dict(Ni=0.62, Cr=0.08, Co=0.1, Al=0.13, Ti=0.012, Ta=0.025, W=0.02, Re=0.013), 8.7, 100, 200),
    "az31": (dict(Mg=0.965, Al=0.027, Zn=0.005, Mn=0.003), 1.8, 200, 200),
    "olivine": (dict(Mg=0.257, Fe=0.029, Si=0.143, O=0.571), 3.4, 120, 200),
    "brass": (dict(Cu=0.65, Zn=0.34, Pb=0.01), 8.5, 80, 200),
    "nmc": (dict(Ni=0.2, Mn=0.025, Co=0.025, O=0.75), 4.7, 120, 200),
    "almgsi": (dict(Al=0.985, Mg=0.007, Si=0.008), 2.7, 120, 200),
    "alcu": (dict(Al=0.975, Cu=0.02, Mg=0.005), 2.8, 120, 200),
    "yalo3": (dict(Y=0.2, Al=0.2, O=0.6), 5.4, 80, 200),
    "nacl": (dict(Na=0.5, Cl=0.5), 2.2, 150, 200),
    "batio3": (dict(Ba=0.2, Ti=0.2, O=0.6), 6, 80, 200),
    "fept": (dict(Fe=0.5, Pt=0.5), 15, 30, 200),
    "cdte": (dict(Cd=0.5, Te=0.5), 5.8, 80, 200),
    "bi2te3": (dict(Bi=0.4, Te=0.45, Se=0.15), 7.7, 60, 200),
    "carbon": (dict(C=1), 2, 60, 200),
    "siGe": (dict(Si=0.75, Ge=0.25), 3.2, 100, 200),
    "mullite": (dict(Al=0.286, Si=0.095, O=0.619), 3.1, 120, 200),
    "cu": (dict(Cu=0.99, Ag=0.01), 8.9, 80, 200),
    "b_steel": (dict(Fe=0.7, Cr=0.18, Ni=0.09, Mn=0.02, Si=0.01), 7.9, 0, 15),
    "b_glass": (dict(Si=0.25, O=0.6, Na=0.1, Ca=0.05), 2.5, 0, 15),
    "b_ti": (dict(Ti=1), 4.5, 0, 20),
    "b_apatite": (dict(Ca=5 / 21, P=3 / 21, O=13 / 21), 3.2, 0, 15),
    "b_basalt": (dict(Si=0.18, O=0.6, Al=0.06, Fe=0.04, Mg=0.04, Ca=0.04, Na=0.03, Ti=0.01), 2.9, 0, 15),
    "b_ni": (dict(Ni=0.8, Cr=0.2), 8.4, 0, 20),
    "b_si": (dict(Si=1), 2.33, 0, 10),
    "b_ferrite": (dict(Fe=0.29, Zn=0.07, Mn=0.07, O=0.57), 5, 0, 15),
}
# The nine of the committed fixture: no aluminium in any, and on each the shipped background names exactly the elements that are there. On
# six of them another background of the comparison names a wrong element or misses one (docs/parity.md, "The proposer's background").
FIXTURE = [("steel316", 1e6), ("gaas", 1e6), ("sic", 1e6), ("srtio3", 1e6), ("linbo3", 1e5), ("ceo2", 1e6), ("mos2", 1e6), ("apatite", 1e5), ("b_ni", 1e6)]


def mac(el, e):
    en, m = MAC[Z[el]]
    return np.exp(np.interp(np.log(np.maximum(e, 1e-9)), np.log(en), np.log(m)))


def sigma(e, r):
    return np.sqrt(np.maximum(2.5 * (e - 5.8987) * 1000 + r * r, 1)) / FWHM / 1000


def peak(at, energies, r, tail=None):
    """Counts per channel of a line of area 1; tail = (share, decay keV) adds the exponential tail of incomplete charge collection."""
    de = energies[1] - energies[0]
    s = sigma(at, r)
    g = np.exp(-.5 * ((energies - at) / s) ** 2) / s / np.sqrt(2 * np.pi) * de
    if tail:
        f, lam = tail
        g = g + f * (.5 / lam * np.exp((energies - at) / lam + s * s / 2 / lam / lam) * erfc((energies - at) / s / np.sqrt(2) + s / lam / np.sqrt(2)) * de)
    return g


def blur(v, energies, at, r):
    lag = np.arange(-40, 41) * 0.1
    g = np.exp(-.5 * lag ** 2)
    g /= g.sum()
    s = sigma(at, r)
    return sum(gi * np.interp(at + x * s, energies, v) for x, gi in zip(lag, g))


def detector(e):
    return (np.exp(-mac("C", e) * 1.4 * 0.02e-4 * 5 - mac("Si", e) * 2.33 * 0.03e-4 - mac("Al", e) * 2.7 * 0.03e-4)
            * (1 - np.exp(-mac("Si", e) * 2.33 * 450e-4)))


SHELL = {"K": 2, "L": 8, "M": 18}
YIELD = {"K": 1.06e6, "L": 1.0e8, "M": 1.4e9}


def lines(el):
    return DB[el]["Atomic_properties"]["Xray_lines"]


def strength(el, family, beam):
    e = max(d["energy (keV)"] for name, d in lines(el).items() if name[0] == family) * 1.01
    if beam < 1.2 * e:
        return 0
    return SHELL[family] * Z[el] ** 4 / (Z[el] ** 4 + YIELD[family]) / (beam * e) * np.log(max(beam / e, 1.01) * 1.2)


def spectrum(name, total):
    seed = int(hashlib.md5(f"{name}{total}".encode()).hexdigest()[:8], 16)
    rs = np.random.default_rng(seed)
    atoms, density, thickness, beam = SPECIMENS[name]
    r, offset, gain = float(rs.uniform(126, 134)), rs.uniform(-.004, .004), 1 + rs.uniform(-.0005, .0005)
    nominal = np.arange(2048) * .01 - .2
    e = nominal * gain + offset
    mass = {el: x * WEIGHT[el] for el, x in atoms.items()}
    mass = {el: m / sum(mass.values()) for el, m in mass.items()}
    csc = 1 / np.sin(np.deg2rad(35 if thickness == 0 else 20))

    def transmitted(at):
        mu = sum(w * mac(el, at) for el, w in mass.items())
        if thickness:
            q = mu * density * thickness * 1e-7 * csc
            return np.where(q > 1e-9, (1 - np.exp(-q)) / np.maximum(q, 1e-9), 1)
        return 1 / (1 + mu * csc / (4.5e5 / beam ** 1.65))

    # The continuum's size: a pure Al film at 200 kV with 8 counts of continuum below 20 keV beside 32.4 of Al K-alpha.
    low = e[e > .06]
    per = 8 / 32.4 * strength("Al", "K", 200) / (169 * ((200 - low) / low * detector(low)).sum()) * (1 if thickness else 1.5)
    kramers = np.where((e > .06) & (e < beam), (beam - e) / np.maximum(e, .05), 0)
    y = blur(np.where((e > .06) & (e < beam), kramers * detector(np.maximum(e, .06)) * transmitted(np.maximum(e, .06)), 0), e, np.maximum(e, .02), r)
    y = y * per * sum(x * Z[el] ** 2 for el, x in atoms.items())
    grid = {"Cu": .02} if thickness and "Cu" not in atoms else {}
    for el, x in list(atoms.items()) + list(grid.items()):
        for line, d in lines(el).items():
            family, at = line[0], d["energy (keV)"]
            if family not in SHELL or at < .1 or at > e[-1]:
                continue
            area = strength(el, family, beam) * x * d["weight"] * float(detector(np.array([at]))[0])
            if el not in grid:
                area *= float(transmitted(np.array([at]))[0])
            escape = .02 * (1.839 / at) ** 1.5 if at > 1.839 else 0
            y += area * (1 - escape) * peak(at, e, r, (.0095, .073) if at < 4 else None)
            if escape:
                y += area * escape * peak(at - 1.7397, e, r)
    y *= total / y.sum()
    counts = [int(v) for v in rs.poisson(np.maximum(y, 0))]
    return {"name": name, "tot": total, "counts": counts, "offset": float(nominal[0]), "scale": .01, "beam": float(beam),
            "elements": sorted(set(atoms) | ({"Cu"} if thickness else set()))}


if __name__ == "__main__":
    wanted = [(n, t) for n in SPECIMENS for t in (1e5, 1e6, 1e7)] if sys.argv[1] == "--all" else FIXTURE
    with open(sys.argv[-1], "w") as out:
        json.dump([spectrum(n, t) for n, t in wanted], out, separators=(",", ":"))
        out.write("\n")
