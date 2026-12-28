"""Pins for the typed density of the Cliff-Lorimer absorption correction (SpectroKit#62).

exSpy's Cliff-Lorimer correction takes the specimen's density as the weight mean of the pure-element densities, with O and N at the density of the gas.
For a few oxides and a nitride of known density this plants the line intensities a flat film would give (Beer-Lambert through the real mass
thickness, exSpy's own `get_abs_corr_zeta`), then runs exSpy's own `EDSTEMSpectrum.quantification`:

  exspy   as a user calls it: `absorption_correction=True, thickness=t`, the other numbers at their defaults (and once to tight convergence);
  typed   the same call on a subclass whose `CL_get_mass_thickness` returns density x thickness. The loop, the coefficients and the ratios stay exSpy's.

Writes Tests/SpectroEDXTests/Fixtures/edx-density-exspy.json.

    References/python/bin/python -I -B tools/edx-density/pins.py
"""
import json, pathlib, warnings
import numpy as np
warnings.filterwarnings("ignore")
import hyperspy.api as hs
hs.preferences.General.show_progressbar = False
import exspy
from exspy.signals import EDSTEMSpectrum
from exspy.material import atomic_to_weight
from exspy._misc.eds import utils as utils_eds

OUT = pathlib.Path(__file__).resolve().parents[2] / "Tests/SpectroEDXTests/Fixtures/edx-density-exspy.json"

# name, atoms, crystal density g/cm3 (CRC Handbook), k-factors (planted: any set does, the same one makes and reads the intensities)
MATERIALS = [
    ("MgO", {"Mg": 1, "O": 1}, 3.58, [1.05, 1.90]),
    ("Al2O3", {"Al": 2, "O": 3}, 3.97, [1.02, 1.90]),
    ("SiO2 (quartz)", {"Si": 1, "O": 2}, 2.65, [1.00, 1.90]),
    ("TiO2 (rutile)", {"Ti": 1, "O": 2}, 4.23, [1.08, 1.90]),
    ("SrTiO3", {"Sr": 1, "Ti": 1, "O": 3}, 5.11, [1.90, 1.08, 1.90]),
    ("Si3N4", {"Si": 3, "N": 4}, 3.17, [1.00, 2.60]),
]


class TypedDensity(EDSTEMSpectrum):
    density = None

    def CL_get_mass_thickness(self, weight_percent, thickness):
        return np.full_like(np.asarray(weight_percent[0].data, dtype=float), self.density * 1e3 * thickness * 1e-9)


def spectrum(cls, elements, lines):
    s = cls(np.ones([1, 2, 64]))
    ax = s.axes_manager.signal_axes[0]
    ax.scale = 1e-2; ax.units = "keV"; ax.name = "Energy"
    s.set_microscope_parameters(beam_energy=200, live_time=1, tilt_stage=0, azimuth_angle=0, elevation_angle=18, energy_resolution_MnKa=130, beam_current=1)
    s.set_elements(elements); s.add_lines(lines)
    return s


def signals(lines, values, title=None):
    out = []
    for line, v in zip(lines, values):
        sig = hs.signals.BaseSignal(np.full((1, 2), float(v))).T
        sig.metadata.set_item("Sample.xray_lines", [line]); sig.metadata.set_item("Sample.elements", [line.split("_")[0]])
        out.append(sig)
    return out


def quantify(cls, elements, lines, intensities, k, t, density=None, **kw):
    s = spectrum(cls, elements, lines)
    if density is not None: s.density = density
    comp, mt = s.quantification(signals(lines, intensities), "CL", k, composition_units="atomic", absorption_correction=True, thickness=t,
                                navigation_mask=None, show_progressbar=False, **kw)   # the placeholder spectrum would read as vacuum

    return [float(np.ravel(c.data)[0]) for c in comp], float(np.ravel(mt.data)[0])


cases = []
for name, atoms, density, k in MATERIALS:
    elements = list(atoms); lines = [e + "_Ka" for e in elements]
    order = sorted(range(len(elements)), key=lambda i: elements[i])     # exSpy sorts elements and lines; keep every list in its order
    elements = [elements[i] for i in order]; lines = [lines[i] for i in order]; k = [k[i] for i in order]
    at = np.array([atoms[e] for e in elements], float); at *= 100 / at.sum()
    wt = np.array(atomic_to_weight(list(at), elements))
    toa = spectrum(EDSTEMSpectrum, elements, lines).get_take_off_angle()
    for t in (50.0, 100.0, 200.0):
        mass = density * 1e3 * t * 1e-9                                                                   # kg/m2
        ws = signals(lines, wt); mts = ws[0].deepcopy(); mts.data = np.full_like(mts.data, mass)
        acf = np.asarray(utils_eds.get_abs_corr_zeta(ws, mts, toa)).reshape(len(lines), -1)[:, 0]
        intensities = 1e5 * wt / 100 / np.array(k) / acf
        rule, rule_mt = quantify(EDSTEMSpectrum, elements, lines, intensities, k, t)
        rule8, _ = quantify(EDSTEMSpectrum, elements, lines, intensities, k, t, convergence_criterion=1e-8, max_iterations=200)
        typed, typed_mt = quantify(TypedDensity, elements, lines, intensities, k, t, density=density, convergence_criterion=1e-8, max_iterations=200)
        cases.append({"material": name, "elements": elements, "lines": lines, "kFactors": k, "densityGPerCm3": density, "thicknessNm": t,
                      "takeOffDegrees": float(toa), "atomicPercentTruth": at.tolist(), "intensities": intensities.tolist(),
                      "exspyDefault": rule, "exspyDefaultMassThickness": rule_mt, "exspyConverged": rule8, "typed": typed, "typedMassThickness": typed_mt})
        print(f"{name:15s} {t:5.0f} nm  truth {np.round(at, 2)}  exSpy {np.round(rule8, 2)} (rho {rule_mt / t * 1e6:.2f})  typed {np.round(typed, 4)}")
OUT.write_text(json.dumps({"hyperspy": hs.__version__, "exspy": exspy.__version__, "cases": cases}, indent=1) + "\n")
print("wrote", OUT, len(cases), "cases")
