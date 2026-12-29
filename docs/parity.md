# Parity checklist: SpectroKit against exSpy and HyperSpy

What SpectroKit has of exSpy's and HyperSpy's EDS and EELS API, row by row, what shows it, and what is next. Audited from the
source on disk on 2026-10-21 for 0.8.0 (the walk of every public method of `exspy/signals/{eds,eds_tem,eds_sem,eels,dielectric_function}.py`,
`exspy/models/*`, `exspy/components/*`, `exspy/utils/*`, `exspy/material.py`, and the tests in `exspy/tests/` for tolerances).

**Reference.** exSpy 0.3.2 and HyperSpy 2.4.0 in `References/python` (gitignored; `tools/reference/setup.sh` builds it from `tools/reference/requirements.txt`);
fixtures stay pinned to exSpy `7185a4d1` (`References/exspy-7185a4d1`) with RosettaSciIO 0.14.0, NumPy 2.5.4, SciPy 1.18.1, except the
0.8.0 maps fixture, which is exSpy 0.3.2's own output (`tools/edx-quant-maps/pins.py`). The public methods were read from the installed
modules; the tolerance column is what exSpy's own test files assert (`assert_allclose` defaults are rtol 1e-7).

**Validation: none.** Agreement with exSpy is agreement, not truth. Every EDX quantification and every EELS thickness or areal
density SpectroKit returns says `validation: "none"`; nothing here is validated on a sample of known composition or
thickness. A BIT or TOL row below means "reproduces what exSpy returned", never "is right". Where a row is also checked
against planted truth, the evidence column says so.

## States, codes and priorities

| state | meaning |
|---|---|
| present | the function exists and is compared with the reference (codes BIT, TOL, DEV, NOPIN) |
| partial | part of the item exists, part does not (code PART) |
| missing | not ported (code NO) |
| not planned | out of scope, with the reason in the priority column (code NP) |

| code | meaning |
|---|---|
| BIT | bit-identical to the pin (a measured fact, not a requirement: numerics are held to the tolerance the Python package's own tests use; readers, I/O, indices and metadata exact, D17) |
| TOL | within a stated tolerance (the measured value is often far smaller) |
| DEV | ported with a stated deviation (named in the code or the evidence) |
| NOPIN | ported, but no exSpy output is compared (truth, constants or source reading only) |
| PART / NO / NP | partial / not ported / not planned |

Priority: **study** = on Paul's path (the TEM study, the two apps' open kit asks: public quantification, the EDX fit accuracy, EDS
calibration and `rebin`, the EELS model fit and what it stands on); **useful** = worth porting soon; **not planned: reason**.
"package" in the SpectroKit column means the code exists and is tested but is not public API: a consumer cannot call it.

## CI portability

The macos-26 runner at `0653404` refuted cross-CPU bit parity for the Savitzky–Golay coefficients and edge fits.
0.5.2 keeps the LAPACK SVD solve (as SciPy) and adds a documented automatic-tolerance tie rule. The raw SciPy and exSpy fixtures are retained;
`portable-thresholds.json` adds the pinned Python policy oracle.

| Check | Status | Evidence |
|---|---|---|
| CI gate exit and consumer target inventory | regression tested | `CIScriptTests`: propagate a failing test through `tee`; tolerate absent build backend directories |
| Scan-to-spectrum mask transport and pooling (`MaskTransport`, `PoolBuilder`) | regression tested | no exSpy counterpart; pinned to a NumPy transcription of the app source: `RegistrationTests.numpyTranscriptionPins`, 2e-12 bound, measured gap 0; sparse form `MaskTransport.regions` equal to the dense transport of each region (overlap, footprints exact; inside-grid area 1e-12), SparseMaskTransportTests |
| Line-profile pooling (`SpectrumLineProfile`, hard) | pinned | scikit-image 0.26.0 `measure.profile_line(order=0, linewidth=w)` on axis-parallel lines, odd width on a pixel line and even width on a half-pixel line: exact (gap 0); oblique, polyline, fractional and off-grid paths pinned to a NumPy transcription of the kit's geometry (gap 0); `SpectrumToolsPinsTests` |
| Line-profile pooling (`.bilinear`) | pinned | `profile_line(order=1, linewidth=w)`, integer width, oblique line inside the image, `spacing = length / (n - 1)`: 2.4e-15 relative (bound 1e-12) |
| Savitzky-Golay smoothing (`SpectrumSmoothing.savitzkyGolay`) | pinned | `scipy.signal.savgol_filter(x, w, p, mode)` for interp, mirror, nearest, constant, wrap and HyperSpy 2.4.0 `smooth_savitzky_golay`: 5.8e-13 relative (bound 1e-9, SciPy `assert_allclose` default rtol is 1e-7); derivatives not offered; not bit for bit (unlike the EELS threshold derivative) |
| EELS per-edge windows (`EdgeWindows`, `EELSModelFit.fit(edgeWindows:)`, `EELSBackground.preview`) | regression tested | the convention is GMS's and eels.info's (a power law on a window below each edge, the edge fitted on a signal window above it); no Python parity for the windowing, planted truth only (`EdgeWindowsTests`: C K, N K, O K 3:1:2 recovered to 4 %, the one-range fit 30 % off; with `stripPrecedingEdges` (off by default: on the real a-C maps the convolved C K model over-strips O K) each fitted edge is stripped before the next, so N K inside the C K tail is recovered to 3 % where an unstripped fit reads 75 % low; two edges 85 eV apart take a fallback background window with a note); each edge also carries `intensityStd`, a 1σ from Poisson counts and the background (A, r) sandwich covariance (the concept of Egerton's h factor; nil with stripping after the first edge), each part times the reduced χ² of its own window where that is above 1 ("Errors that grow with a bad fit", below), tested against a numerical propagation to 1e-3 and, as a Monte Carlo of one seeded fixture at high counts with stripping off, against the scatter of 300 noisy realizations within 15 %; the power law's two-area estimate in `preview` is HyperSpy's (pinned elsewhere); `validation: "none"` |
| Gaussian smoothing | pinned | `scipy.ndimage.gaussian_filter1d(sigma, truncate=4, mode)` all five modes: 8e-16 relative |
| Moving average | pinned | `scipy.ndimage.uniform_filter1d(size, mode)` all five modes, odd and even sizes: 2.9e-15 relative |
| Sparse region transport (`MaskTransport.regions`) | regression tested | equals the dense `transport(mask:)` of each region: overlap, footprints, reports, pooled spectra exact; also against `registration-pins.json` (2e-12) |


## End-to-end matrix

`EDXMatrixTests` (`tools/edx-matrix/pins.py`) runs exSpy 0.3.2's whole window route on 288 planted spectra: 12 materials
(Al-4Cu, SrTiO3, FePt, NiAl, Ti-6Al-4V, 316 steel, GaAs, SiGe, ZrO2, MgAl2O4, CuZn, AuAg), 10, 50 and 150 nm, two detector
set-ups, 80 and 300 kV, and two doses. The chain covers take-off, windows with the merge, net counts, Cliff-Lorimer thin and
with absorption, weight and atomic percent, and mass thickness. Each step is held to the tolerance in its row below, and the
absorption loop must stop on the same iteration.

## Summary

| state | EDS | EELS | shared | all |
|---|---|---|---|---|
| present | 26 | 25 | 12 | 63 |
| partial | 8 | 2 | 0 | 10 |
| missing | 13 | 9 | 1 | 23 |
| not planned | 4 | 4 | 0 | 8 |
| rows | 51 | 40 | 13 | 104 |

Recounted from the rows themselves at 0.10.0 (a script over the seven-column tables; it reproduces the 0.8.1 summary of 88 rows exactly). The 0.9.0 summary had not been
recounted after the 0.9.0 EELS rows were added, so the EELS column moves by more than the 0.10.0 changes alone (Richardson-Lucy now present, the MLLS fit added); the EDS column gains
four rows (sum and escape peaks, k-factor import, sigma on wt% and at%, the per-region result). The three-column tables above (CI portability, with the new line-profile,
smoothing and sparse-transport rows) are not part of this count.

Of the present rows: BIT 11, TOL 34, DEV 9, NOPIN 5, NO 2, and two rows with their own code (EXACT, NP). By priority: study 69 rows
(55 present, 14 partial or missing), useful 27,
not planned 8.

Before this audit (0.7.1): 88 rows, 8 BIT, 21 TOL, 7 DEV, 10 PART, 2 NOPIN, 32 NO, 8 NP. 0.8.0 makes quantification public (7 rows from package or missing to public present or deviating).

Where SpectroKit's strength is. EDS: the line table, X-ray windows and net counts, Cliff-Lorimer, zeta, cross section, the absorption iteration and
the line model's columns reproduce exSpy within exSpy's own test tolerances (most to 1e-9) on pinned cases. EELS: fixed-threshold, gradient and zero-loss
log-ratio routes agree with the raw pins at the bounds below; automatic SG thresholds follow the documented policy oracle and deliberately
differ from raw SciPy where the CPU-dependent tie rule says so.

### The largest gaps, in the order the study needs them

1. **What remains of the EELS chain** (0.9.0 landed alignment, power-law extrapolation, Fourier-log and Fourier-ratio, and the multi-edge model fit on 20 K and L edges):
   fine structure and a free onset energy in the model, `kramers_kronig_analysis`, hydrogenic and Dirac GOS. Open work is in the issues.
2. **The dielectric function** (`kramers_kronig_analysis`) and the EELS model on real data (no validation yet).
3. **EDS calibration and model operations**: `rebin`, `get_calibration_from`, `calibrate_xray_lines`, free/fix of line parameters, the public
   background-window parameters (`line_width`, `windows_width`, `integration_window_factor`), `vacuum_mask` (the mask is an input now).
4. **EDX fit accuracy on real Al alloys** (Mg K alpha about 300 counts low, Si K alpha 20 % low against the whole planted peak on the simulated recipe-A pool (Si internal fluorescence below), sigma 5 to 12 % small; auto ID misses Mg in 37 of 38
   Al-Mg-Si files): the diagnosis needs the pure-Al standard; SpectroKit#8 carries the cause as far as it is known.
5. **The app-side `@testable` reach**: 0.9.0 opened `PooledQuantificationInput`'s fields and the window, segment and proposal initialisers; the next release opens `UnlistedLineCheck.Candidate` and `.Move` (fields and initialisers) and `UnlistedLineCheck.init` with its stored fields (SpectroKit#13). Nothing the apps reach stays `package`.

## EDS

### Elements, lines, line table

| exSpy / HyperSpy | SpectroKit | state | code | priority | upstream tolerance (test file) | evidence |
|---|---|---|---|---|---|---|
| `EDSSpectrum.set_elements`, `add_elements` | element lists are plain input (`FitSettings.elements`, `QuantificationMethod.elements`, `ElementWindows.Pick`); no metadata tree | partial | PART | useful | no numeric test (`tests/signals/test_eds_sem.py::test_add_elements`, names only) | H and He are dropped where exSpy keeps them: SpectroEDXTests/SpectroscopyCoreTests `testHeliumAndHydrogenAreDroppedWhereExspyKeepsThem`; the bookkeeping itself is not compared |
| `EDSSpectrum.set_lines`, `add_lines` (`only_one`, `only_lines`) | `XRayLines.defaultLines`, public as `EDSWindowPath.lines(forElements:axis:beamEnergyKeV:onlyOne:onlyLines:)`; the public `ElementWindows.build(picks:)` defaults to a different rule (`ElementWindows.defaultFamily`: K up to 20 keV, else L) | present | DEV | study | no numeric test (`test_eds_sem.py::test_add_lines`, names only) | `testDefaultLineChoiceMatchesExspy` (lists equal on 2 axes x 4 beam energies, for `defaultLines`); SEMEDSParityTests on TM002 at 5, 10, 20 and 30 kV (exact, below); the deviation of the public default is named in `ElementWindows` |
| `utils.eds.get_xray_lines` (`weight_threshold`, `energy_range`, `only_lines`) | `XRayLines.lines(of:)`, `.all`, `.linesInRange` | partial | PART | useful | `tests/misc/test_eds.py` (names, energies; exact) | `testDefaultLineChoiceMatchesExspy`, `testEmptyOnlyLinesIsNoFilter`; the weight and energy filters are not exposed |
| `utils.eds.get_xray_lines_near_energy`, `print_lines_near_energy`, `print_lines`, `EDSSpectrum.print_lines*` | not in Sources: the rule is re-implemented inside the test over `XRayLines.all` | missing | NO | useful | `tests/misc/test_eds.py::test_xray_lines_near_energy` (exact line lists) | SpectroEDXTests/PeakGateTests `testP1LineLookupEqualsExSpy` (360 lookups equal) checks the table through that rule |
| `material.elements` X-ray lines (Chantler energies, EPQ weights) | `XRayLines.all` (947 rows, Z 1...92), `XRayLines.line(_:)` | present | BIT | study | exact table; no tolerance (`tests/misc/test_eds_utils.py`) | SpectroEDXTests/LineTableParityTests `testEveryLineOfTheTableEqualsExSpy`: all 947 rows (Z, line, energy, weight, order) `==` exSpy's own loader (`tools/edx-lines/pins.py`); also SpectroEDXTests/SpectroscopyCoreTests `testLineTableIsExspyVerbatim` and SpectroEDXTests/PeakGateTests `testP1LineEnergyAndWidthEqualExSpy` |
| `material.elements` general and physical properties (Z, atomic weight, density) | `QuantElementData` (package, Z 1...95) | partial | PART | useful | `tests/misc/test_material.py` (allclose defaults) | used inside the pins (`testCuSnWeightToAtomic`, `testCliffLorimerAlZnAndFePt`); not exposed |
| `material.elements` binding energies, EELS `threshold` and `edge` fields | none (EELS has three onsets, see below) | missing | NO | study | no numeric test; data table |  |
| `material.atomic_number_to_name` | none | missing | NO | useful | none |  |
| `utils.eds.get_FWHM_at_Energy` | `XRayLines.fwhm(resolutionMnKaEV:atEnergy:)` | present | TOL | useful | `test_eds.py` (allclose defaults) | `testFWHMLawMatchesExspy` (about 20 values, 1e-15 absolute), `testP1LineEnergyAndWidthEqualExSpy` (1e-14 relative) |

### Windows and line intensities

| exSpy / HyperSpy | SpectroKit | state | code | priority | upstream tolerance (test file) | evidence |
|---|---|---|---|---|---|---|
| `get_lines_intensity` (net counts of integration windows less background windows) | `ElementWindows.build(picks:...)`, `ElementWindows.netCounts`, `.maps`, `.integratedMaps` (public); sigma added | present | BIT | study | `test_eds_tem.py::test_intensity` atol 1e-1; uint input rtol 0.03; `test_eds_sem.py::test_background_substraction` atol 1e-3 | FePt and TM002 net counts equal (`testFePtPins`, `testTM002Pins`, `==` on integer sums); WindowGateTests `testLineIntensitiesEqualExSpyOnEveryPlantedSpectrum` (26 280 values, 4e-16 relative). Two checked lines of one element closer than a window are clipped (`clipOverlaps`), which exSpy does not do |
| `estimate_integration_windows` | `WindowIntensity.integrationWindows` (package), used by `ElementWindows.build` at width 2.0 | present | BIT | study | `test_eds_sem.py::test_estimate_integration_windows` atol 1e-2 | `testFePtPins`, `testTM002Pins` (windows `==`), WindowGateTests `testWindowsEqualExSpy` |
| `estimate_background_windows` (with the merge of overlapping windows) | `BackgroundWindows.estimate`, `.merge` (package), used at `line_width` [2,2], `windows_width` 1 | present | BIT | study | `test_eds_sem.py::test_background_substraction` atol 1e-3 | `testFePtPins`, `testTM002Pins` (merged windows at [2,2] and [5,2]), `testMgAlSiMergedBackgroundSitsOnSiliconsFlank`, `testWindowsEqualExSpy` |
| the window parameters of the three rows above (`integration_window_factor`, `line_width`, `windows_width`, `xray_lines`) | `EDSWindowPath.integrationWindows(_:width:resolutionMnKaEV:)`, `.backgroundWindows(_:lineWidth:windowsWidth:resolutionMnKaEV:)`, `.intensities(counts:axis:integrationWindows:backgroundWindows:)` (public), over the package functions | present | TOL | study | as the three rows above | `testTM002Pins` at [5,2] and 2.1 FWHM; SEMEDSParityTests on the m7 TM002 bundles at [5,2], [2,2] and 2.1 FWHM (rtol 1e-7, below) |
| `EDSSpectrum.sum` | `SpectrumImage.sum(mask:)`, `windowSums` (dense and sparse); exact UInt64; live time is passed through, not summed | present | NOPIN | study | `test_eds_tem.py::test_sum_live_time*` allclose defaults | CountsGateTests `testC1*`, `testC2*`, `testC3NoWrapAndNoLiveTimeProduct`: equal to a NumPy decode and planted draws; exSpy's `sum` was only probed (design note edx-stage-gates, archived in the suite's private folder, section 3, G-C) |
| `EDSSpectrum.rebin` | none | missing | NO | study | `test_eds_tem.py::test_rebin_live_time`, `test_offset_after_rebin` (allclose defaults) |  |
| `LazyEDS*Spectrum` | none (a sparse store exists instead) | not planned | NP | not planned: lazy dask signals; the kit's sparse store is the lazy form | none |  |
| `EDSSpectrum.plot`, `add_xray_lines_markers`, `remove_xray_lines_markers` | none (headless) | not planned | NP | not planned: plotting; the kit is headless | none |  |

### Geometry and microscope

| exSpy / HyperSpy | SpectroKit | state | code | priority | upstream tolerance (test file) | evidence |
|---|---|---|---|---|---|---|
| `get_take_off_angle`, `utils.eds.take_off_angle` | `EDXQuantification.takeOffAngle` (public, 0.8.0), `TakeOff.angle` (package) | present | DEV | study | `test_eds.py::test_takeoff_angle` and `test_eds_sem.py::test_take_off_angle*` allclose defaults | `testTakeOffPins` (6 cases, 1e-9 relative); a missing tilt, azimuth or elevation is refused where exSpy fills 0, 0, 35 deg. A GMS file (mac4DSTEM#168): one detector from `EDS.Detector Info.Azimuthal/Elevation angle` and the tilt from `Microscope Info.Stage Position.Stage Alpha/Beta`, as RosettaSciIO maps them; each missing tag is refused by name (same deviation), a stored solid angle ≤ 0 is refused where exSpy ignores it, and an absent one weights the one detector 1 (no effect on the angle) |
| `set_microscope_parameters` (beam energy, tilt, live time, azimuth, elevation, Mn Ka resolution, beam current) | `SpectrumImageMetadata` read from the file, `BeamEnergy.resolve`; no mutable metadata tree | partial | PART | study | `test_eds_tem.py::test_metadata` (approx_equal, exact values) | `testTheDM4EnergyAxisAndMetadataAreTheFiles`, `testTheVeloxOpenerCarriesTheFilesAxisAndMetadata` |
| `get_calibration_from` (TEM and SEM) | none | missing | NO | study | `test_eds_tem.py::test_get_calibration_from` (exact metadata) |  |
| `EDSTEMSpectrum.get_probe_area` | `ZetaFactor.doseCrossSection` takes `probeAreaNm2`; `EDXQuantificationMethod.crossSection(…, probeAreaNm2:)` (public, 0.8.0) | partial | PART | useful | `test_eds_tem.py::test_get_probe_area*` atol 1e-3 | the probe area is a typed input; deriving it from the navigation pixel size (and the µm/nm conversion of `test_quant_cross_section_units`) is the caller's. `test_get_probe_area*` not compared |
| `EDSTEMSpectrum.vacuum_mask` | none; `quantifyMaps` takes the mask as input | missing | NO | study | `test_eds_tem.py::test_vacuum_mask*` (mask equality) |  |
| `EDSTEMSpectrum.decomposition` | none | missing | NO | useful | `test_eds_tem.py::test_decomposition` |  |

### Quantification

| exSpy / HyperSpy | SpectroKit | state | code | priority | upstream tolerance (test file) | evidence |
|---|---|---|---|---|---|---|
| `quantification(method="CL")` | `EDXQuantification.quantify`, `.quantifyMaps` with `.cliffLorimer(kFactors:thicknessNm:)` (public, 0.8.0); `CliffLorimer` (package); `PooledQuantifier.run` (pooled spectrum, unchanged) | present | TOL | study | `test_eds_tem.py::test_quant_lorimer*` atol 1e-3 on percent | EDXQuantificationTests `everyRunMatchesExspy`: 36 runs x 12 pixels (tight-convergence runs compared at 1e-5) of exSpy's own `quantification`, atol 1e-3 percent; EDSQuantPinsTests (at least 10 cases, 1e-9). Typed k-factors; a single line above the floor is a refusal unless `singleLine: .exspyHundredPercent` |
| (none) a typed density in the CL mass thickness | `EDXQuantificationSetup.densityGPerCm3`, `QuantificationMethod.densityGPerCm3` | present | DEV | study | none: exSpy's `CL_get_mass_thickness` always takes the weight mean of the element densities | `TypedDensityTests` on `edx-density-exspy.json` (exSpy 0.3.2 run with its rule; planted films of six compounds): without a density the kit equals exSpy; with it the planted at% come back in all 18 cases. See "Oxides" below |
| `quantification(method="zeta")` | `EDXQuantification.quantify`, `.quantifyMaps` with `.zeta(zetaFactors:)` (public, 0.8.0); `ZetaFactor` (package) | present | TOL | study | `test_quant_zeta` atol 1e-3 | `everyRunMatchesExspy` (percent atol 1e-3, mass thickness rtol 1e-7, with absorption rtol 1e-5); `testZetaWithoutAbsorption` (1e-9). Dose = live time x beam current / e, per pixel when `liveTimesSeconds` is given |
| `quantification(method="cross_section")` | `EDXQuantification.quantify`, `.quantifyMaps` with `.crossSection(sectionsBarn:probeAreaNm2:)` (public, 0.8.0) | present | TOL | study | `test_quant_cross_section*` atol 1e-3 | `everyRunMatchesExspy` (atomic percent atol 1e-3, atoms rtol 1e-7, with absorption 1e-5: exSpy's atoms lag its last composition update by 4e-6); `testZetaAndCrossSectionPins` (hand-recorded, 1e-9). The fixture-driven set is the gap the old audit listed, now closed |
| `absorption_correction=True`, `get_abs_corr_zeta`, `get_abs_corr_cross_section` (iteration to convergence) | `EDXAbsorptionSetting` on any `EDXQuantificationSetup` (public, 0.8.0); `AbsorptionCorrection` (package); the four-detector geometry stays package | present | DEV | study | `test_quant_lorimer_ac`, `test_quant_zeta`, `test_quant_cross_section_ac` atol 1e-3 (1e-5 between equal routes) | `everyRunMatchesExspy` absorption runs (percent atol 1e-3 as exSpy; the per-pixel iteration agrees with exSpy's image-wide one to better than 1e-9 on the pinned cases); EDSQuantPinsTests iteration-for-iteration on `.exspySigned`. Registered deviation: absolute convergence criterion by default |
| `CL_get_mass_thickness` | `EDXQuantificationPixel.massThickness` and `EDXQuantificationMaps.massThickness` (public, 0.8.0): CL with `thicknessNm`, zeta, cross section | present | TOL | study | `test_CL_get_mass_thickness` allclose default rtol 1e-7 | `clMassThicknessEqualsExspyCLGetMassThickness`, `everyRunMatchesExspy` (CL absorption, zeta, and cross-section mass thickness; exSpy returns none for cross section, so the pin is its own `get_abs_corr_cross_section` total-mass formula on its atoms, `tools/edx-quant-maps`); `testMassThicknessCL` (1e-9) |
| `cross_section_to_zeta`, `zeta_to_cross_section` | `EDXQuantification.zetaFactors(fromCrossSectionsBarn:elements:)`, `.crossSectionsBarn(fromZetaFactors:elements:)` (public, 0.8.0) | present | TOL | study | `test_edx_cross_section_to_zeta`, `test_zeta_to_edx_cross_section` atol 1e-3 | `conversionsAndRefusals` (round trip 1e-9); `testZetaAndCrossSectionPins` (1e-9) |
| `quantification` over a spectrum image (per-pixel maps, `navigation_mask`, `closing`, `plot_result`) | `EDXQuantification.quantifyMaps(intensityMaps:rows:columns:setup:navigationMask:liveTimesSeconds:)` returning `EDXQuantificationMaps` (public, 0.8.0), parallel over pixels | present | DEV | study | `test_quant_lorimer_mask` atol 1e-3 (mask → 0); every method over an image with `test_quant_*` atol 1e-3 | `everyRunMatchesExspy` (mask → 0; exSpy masks CL only, this port every method; exSpy builds a vacuum mask by default, this port takes it as input), `aLargeImageEqualsPixelByPixelAcrossTheChunks`, `liveTimeNormalisedDoseScalesMassThicknessAndNotTheComposition`. Not ported: `vacuum_mask` threshold and `closing` (the caller passes the mask), `plot_result`. Failed pixels are NaN with a reason, not a number |
| `material.weight_to_atomic`, `atomic_to_weight` | `EDXQuantification.weightToAtomic`, `.atomicToWeight` (public, 0.8.0); `CompositionConversion` (package) | present | TOL | study | `tests/misc/test_material.py::test_weight_to_atomic`, `test_atomic_to_weight`, `test_multi_dim` allclose defaults, atol 1e-3 | `conversionsAndRefusals`; `testCuSnWeightToAtomic` (1e-9) and inside every quantification pin |
| `material.mass_absorption_coefficient`, `mass_absorption_mixture` | `MassAbsorptionTable.mac`, `.mixture` (package; not exposed) | present | DEV | useful | `test_material.py::test_mac`, `test_mixture_mac` allclose defaults; `assert_array_almost_equal` 6 decimals | `testMassAbsorptionPins` (about 10 values, 1e-9); the table's trailing (0, 0) sentinel is stripped and an energy outside the table is refused (`testSentinelIsStrippedAndOutsideTableRefuses`) where exSpy runs off the array |
| `material.density_of_mixture` | none | missing | NO | useful | `test_material.py::test_density_of_mixture` allclose defaults |  |
| `utils.eds.electron_range`, `xray_range` | none | missing | NO | useful | `test_eds_sem.py::test_electron_range`, `test_xray_range` allclose defaults |  |
| (none) k-factor table import | `KFactorImport.parse`, `typedK`, `apply`, `cliffLorimerFactors` (public, 0.10.0) | partial | PART | study | none for the table; the convention is `quantification_cliff_lorimer`, tests atol 1e-3 on percent | SpectroEDXTests/KFactorImportTests (layouts, refusals by line); SpectroKitParityTests/KFactorImportPinsTests: the planted text in 4 layouts x 2 sets parses to exSpy's documented list `[1, 1.47, 1.72]` and to a second list, and drives the kit's Cliff-Lorimer to exSpy's own weight fractions (32 runs, difference 0.0; `tools/edx-kfactor-import/pins.py`). exSpy has no k table, so the parser itself is planted-text only |
| (none: neither HyperSpy nor eXSpy reports a sigma on a composition) sigma on wt% and at% | `EDXQuantification.quantifyWithSigma` (public, 0.10.0), `EDXQuantificationSigma` | present | NOPIN | study | none | SpectroEDXTests/QuantificationSigmaTests: Monte Carlo over seeded Poisson draws of a planted 3-element case, propagated against standard deviation within 5 % (measured worst: CL 1.0 %, CL with typed-k sigma 0.6 %, CL with absorption 1.7 %, zeta 1.2 %, cross section 1.5 %); two-element CL against the hand-derived sigma to 1e-6. First order. The typed film thickness (`thicknessSigmaNm:`, Cliff-Lorimer) and the dose (`doseRelativeSigma:`, zeta and cross section) add one ln-derivative term each, returned as `weightThicknessSigma`, `atomicThicknessSigma`, `weightDoseSigma`, `atomicDoseSigma` and inside `massThicknessSigma`; SpectroEDXTests/QuantificationSigmaCoverageTests draw the thickness (10 %) and dose (5 %) with their sigma on planted cases: 0.63 to 0.71 within 1 sigma and 0.93 to 0.97 within 2 sigma (before: down to 6 % and 13 %). The detector stays exact; no per-pixel sigma map |
| (none) per-region quant result and report row | `RegionQuantResult.make`, `.csvHeader`, `.csvRow`, `.reportRow`, `.csvLongRows` (public, 0.10.0) | present | NOPIN | useful | none | SpectroEDXTests/RegionQuantResultTests: every number equals the pooled row; k, hash, absorption note, unlisted-line outcome, validation carried; Codable round trip; CSV rows line up with the headers |

### Model

| exSpy / HyperSpy | SpectroKit | state | code | priority | upstream tolerance (test file) | evidence |
|---|---|---|---|---|---|---|
| `create_model` (TEM, SEM), `EDSModel`, `EDSTEMModel`, `EDSSEMModel` objects | `EDSLineModel.build`, `FitSettings`, `EDSFitResult` (public); `EDSFit.run` is package, reached through `PooledQuantifier.run` and `ElementProposer.propose` | partial | PART | study | `tests/models/test_edsmodel.py::test_model_creation` and `_store` (structure only) | no model object, no component handling |
| `EDSModel.add_family_lines` (tied line energies, widths, weights) | `EDSLineModel.build`; Si-escape columns are an option (on by default, off is the parity setting) | present | TOL | study | `test_edsmodel.py::test_lines_intensity` atol 1e-7 | SpectroscopyFitTests `testDesignColumnsMatchHyperspy` (columns 1e-9 of the peak; centres, FWHM, weights 1e-12) |
| `EDSModel.add_polynomial_background(order=6)` | `FitBackground.polynomial(order:)`, `QuantificationMethod.Background.wholeRangePolynomial6` (the parity path, chosen with `.leastSquares`; it was the default from SpectroKit#156 to #60, see "The background under the lines"; the empirical continuum split at the Al K edge, `.empiricalWithAlEdge`, is a choice too). Also with the polynomial the quantification is NOT exSpy's fit as a whole: it fits 0.2 to 20 keV (exSpy: the whole axis; a typed `fitToKeV` gives it), adds Si-escape columns and, where significant, sum peaks, and holds line areas non-negative. Pinned against exSpy: the synthetic closed loop and FePt cropped to 5.5-10 keV (`testFePtLeastSquaresPins`); not pinned on a whole range. On whole-range FePt they differ: exSpy's own `create_model().fit()` gives Fe_Ka 836.58 (and Fe_La -3514.55), a Python replica of the kit's linear fit over 0.2-20 keV with non-negative areas and no escape columns 759.9 (Fe_La 0) | present | TOL | study | `test_edsmodel.py::test_fit` atol 1e-4 on intensities; `test_comparison_quantification` rtol 5e-2 | `testPoly6PathEqualsHyperspyModel` (model equals `as_signal()` to 1e-7 counts) |
| `EDSModel.fit` (`lm`) | `EDSFit.run` (package): a non-negative linear least-squares solve, not an iterative `lm`; Poisson maximum likelihood is an option | present | TOL | study | `test_edsmodel.py::test_fit`, `test_quantification` allclose defaults on [50, 20, 30] | `testClosedLoopRecoversWeightFractions` (1e-4 of truth, 1e-6 of exSpy's fit), `testFePtLeastSquaresPins` (2e-4 of the pin: HyperSpy's `lm` stops short of the minimum; 1e-6 of the exact minimiser) Deviation: the reduced χ² divides the RSS by n − p, HyperSpy's `red_chisq` by n − p − 1 (`model.py:1723`); the RSS is identical and the FePt pin is reproduced as RSS / (n − p − 1). A NaN count or a failed free-block solve is reported not converged, never as converged zeros (SpectroKit#104, `SilentSolverFailureTests`). |
| `EDSModel.fit_background` | none (the background is fitted with the lines) | missing | NO | useful | no numeric test upstream (`fit_background` is exercised through `test_fit`) |  |
| `EDSModel.calibrate_energy_axis` (offset, scale or resolution, one at a time) | `EnergyAxisRefinement.refine` (package; `AxisRefinementResult` public): all three jointly, a different method, read from 0.6 keV up (`AxisRefinementSettings.lowestEnergyKeV`, #63: C and O K-alpha centroids sit 6 to 9 eV under their table energies and tilted the axis) | present | DEV | study | `test_edsmodel.py::test_calibrate_energy_scale` atol 1e-5, `_offset` atol 1e-5, `_resolution` atol 1 | SpectroKit's own method, not a port: `testAxisRefinementRecoversPlantedOffsetAndGain`; SpectroEDXTests/AxisGateTests `testE3RefinementRecoversPlantedOffsetAndGain` (registered finding: 349 of 384 fits outside 1 eV offset, `withKnownIssue`), `testE3ExSpyCalibrationPinsAreTheRecordedSecondEstimate` (exSpy as second estimate); `testLightLineCentroidsBelowTheirTableEnergiesDoNotSetTheAxis` (C and O planted 7 eV low: axis within 1 eV and 0.02 %, Cu K-alpha within 2 eV) |
| `EDSModel.calibrate_xray_lines` | none | missing | NO | study | `test_edsmodel.py::test_calibrate_xray_energy` atol 1e-6, `_weight` atol 1e-3, `_width` atol 1e-2 |  |
| `EDSModel.free_`/`fix_` `sub_xray_lines_weight`, `xray_lines_energy`, `xray_lines_width`, `free_background`, `fix_background` | none: line energies, widths and weights are fixed by the table and the width law | missing | NO | useful | `test_edsmodel.py::test_calibrate_xray_*`, `test_enable_adjust_position` (state flags and the values above) |  |
| `EDSModel.get_lines_intensity` (fitted areas) | `EDSFitResult.values`, `.sigma(at:)`; `PooledQuantification.Row.net`, `.sigma` | partial | PART | study | `test_edsmodel.py::test_lines_intensity` atol 1e-7 | the fit pins above; per-line sigma is not compared with exSpy |
| `EDSModel.enable_xray_lines`, `disable_xray_lines`, `remove`, `as_dictionary`, `plot` | none | not planned | NP | not planned: model-object bookkeeping and plotting; the kit takes the choice as input | `test_edsmodel.py::test_disable_xray_lines`, `test_edsmodel_store` |  |
| `utils.eds.xray_lines_model` (simulated spectrum from lines) | none; `EDSLineModel` builds the same Gaussian columns for fitting | missing | NO | useful | no numeric test upstream (`test_eds_tem.py::test_with_signals_examples`) |  |
| (none: eXSpy's `EDSModel` has `add_family_lines` and no sum or escape model) sum and Si-escape peaks | `EDSSumEscapeFit.run`, `SumEscapeModel`, `SumEscapeResult`; `PooledQuantificationInput.sumEscape` (public, 0.10.0) | present | NOPIN | study | none: no reference exists | SpectroEDXTests/SumEscapeFitTests: noise-free planted c = 1e-8 and f = 0.01 recovered to 0.04 % and 0.04 %, the Ag area biased by the Al+Al sum (2750 against 2000 planted) back to 2000.9; 20 seeded Poisson draws all improve the Ag net, mean c 1.013e-8 (planted 1e-8), sigma_c within 25 % of the spread (measured 4.9e-10 against 5.2e-10); off is bit-for-bit the default fit. `validation: "none"` |
| `exspy.data.EDS_TEM_FePt_nanoparticles`, `EDS_SEM_TM002` | used as test fixtures only | not planned | NP | not planned: bundled example datasets, used as test fixtures | none |  |

## EELS

### Edges, elements, microscope

| exSpy / HyperSpy | SpectroKit | state | code | priority | upstream tolerance (test file) | evidence |
|---|---|---|---|---|---|---|
| `utils.eels.get_edges_near_energy(energy, width, only_major, order)` | `EELSEdgeTable.edges(nearEV:width:onlyMajor:order:)` | present | BIT | study | `tests/signals/test_eels.py::TestEdges*` (exact printed lists) | `EELSEdgeProposerTests`: 120 look-ups on `eels-edges-near-exspy.json` (exSpy 0.3.2), the same names in the same order |
| `EELSSpectrum.add_elements`, `generate_subshells`, `edges_at_energy`, `print_edges_near_energy`; `utils.eels.get_info_from_edges` | none | missing | NO | study | `tests/signals/test_eels.py::TestEdges*` (exact printed lists) |  |
| the edges database (`eels_binding_energies.json`: onsets, major and minor edges) | `CoreLossEdge.bundled`: 20 edges (C, N, O K at 284, 401, 532 eV; K of Mg, Al, Si; L1, L2, L3 of Mg, Al, Si, Fe, Cu) | partial | PART | study | `tests/misc/test_gos.py::test_binding_energy_database` (exact) | EdgeTablePinsTests `testNewEdgesEqualExSpy` (onsets, occupancy ratios) |
| `EELSSpectrum.set_microscope_parameters` (E0, alpha, beta, ...) | `EELSMicroscope` (E0, convergence, collection) | partial | PART | study | no numeric test; `tests/signals/test_eels.py` metadata checks | `EdgeEdgeCaseTests` `testRefusals`; no metadata tree |

### Zero-loss peak, elastic intensity, thickness

| exSpy / HyperSpy | SpectroKit | state | code | priority | upstream tolerance (test file) | evidence |
|---|---|---|---|---|---|---|
| `estimate_zero_loss_peak_centre` (with `mask`, `signal_range`) | `EELSAlignment.zeroLossPeakCentre` (and `ThicknessPixel.zlpCentre`, the unmasked diagnostic) | present | TOL | study | `test_eels.py::test_estimate_zero_loss_peak_centre` allclose defaults (kit: the first argmax's grid value, 1e-12 eV) | SpectroKitParityTests/AlignPinsTests `testZeroLossPeakCentrePins` (plain, masked, spike); SpectroEELSTests/EELSAlignmentTests (first maximum, mask, `signal_range`) |
| `align_zero_loss_peak` (calibrate, subpixel, crop, mask, signal_range, also_align) | `EELSAlignment.alignZeroLossPeak` | present | TOL | study | `test_eels.py::TestAlignZLP` mean/std of the re-estimated centre allclose defaults (with mask atol eps), `calibrate=False` std atol 1e-2, `crop=False` keeps size; kit: offset and scale 1e-12, shifts 1e-9 eV, data rtol 1e-7 + atol 1e-9 x max. Shifts and crops in place at the cube's own precision: a float32 cube is written back as float32, as NumPy writes into the float32 array exSpy keeps (shifts and crop identical to the Doubles'; counts rounded to float32 after each pass, as NumPy does: bit-identical to the Double result rounded once for a single pass, within one float32 ulp with the subpixel pass; EELSCountsTests) | AlignPinsTests `testAlignZeroLossPeakPins` (11 variants incl. `also_align`, mask, spike with and without `signal_range`, ip 3, no-crop, no-subpixel); planted shifts recovered to a quarter channel (EELSAlignmentTests `testPlantedShiftsAreRecovered`). Deviation: without `referencePixel` (exSpy `reference_indices`) the subpixel pass compares with the first unmasked pixel, exSpy with pixel (0, 0) even when it is masked; `testAMaskedFirstPixelIsNotTheReference` and `testTheReferencePixelIsTheCallersChoice` hold exSpy's numbers for `reference_indices` (1, 0) and (2, 0) |
| `get_zero_loss_peak_mask` | `EELSAlignment.zeroLossPeakMask` | present | BIT | study | `test_eels.py::test_get_zero_loss_peak_mask*` exact | AlignPinsTests `testZeroLossPeakMaskPinsAreExact` (widths 5 and 2, with and without `signal_mask`); hand-derived width in EELSAlignmentTests |
| `Signal1D.estimate_shift1D` (`max_shift` is a no-op upstream and not offered) | `EELSAlignment.estimateShift` | present | TOL | study | `test_1D_tools.py::TestAlignTools::test_estimate_shift` atol 1e-3 eV (kit: 1e-9) | AlignPinsTests `testEstimateShiftPins` (windows -3..3 and -4..4, ip 0, 5, 9) |
| `Signal1D.shift1D` (linear; crop; `fill_value`/`expand` not offered) | `EELSAlignment.shift` | present | TOL | study | `test_1D_tools.py::TestAlignTools::test_shift1D` defaults; new offset exact. NOTE exSpy's linear interpolant EXTRAPOLATES beyond the ends (the design note's "NaN" is not what it does; the pins say so) | AlignPinsTests `testShift1DPins` (crop and no-crop, fractional shifts); EELSAlignmentTests (a ramp is exact, crop indices, floor/ceil `value2index`) |
| `estimate_elastic_scattering_threshold` | `ThresholdRule.estimated` over `ElasticThreshold.estimate` (package) | present | DEV | study | `test_eels.py::test_min_in_window_*` atol 1e-2 | The SG solve stays on LAPACK's SVD as in SciPy; automatic SG ties use `64 eps * peak cropped input * coefficient L1`, first channel wins. `portable-thresholds.json` pins 18 routes / 138 pixel answers; 20 differ deliberately from raw exSpy. ThicknessPinsTests / RefuterRegressionTests hold channels exactly and I0/It to 1e-12 relative, t/lambda to 1e-12 absolute. Explicit tolerance and gradient retain exact comparisons. Even/short windows and unsupported orders are refused. |
| `estimate_elastic_scattering_intensity` (threshold as float, signal or estimated; zero-loss sum) | `ThresholdRule` (`.fixed`, `.estimated`, `.perPixel`) giving `ThicknessPixel.i0`; summed in NumPy's order | present | TOL | study | `test_eels.py::test_estimate_elastic_scattering_intensity` 6 decimals | `testFixedThresholdPins`, `testEstimatedThresholdPins` (I_0 1e-12 relative; automatic SG uses the policy deviation above). Binned axes only (the Simpson path for unbinned axes is not ported); a Python `int` threshold (a channel index) cannot be expressed; `.perPixel` out of the axis gives a nil pixel where exSpy raises (design note eels-slice-1, archived in the suite's private folder, sections 1 and 3) |
| `estimate_thickness` (log ratio, `threshold` or `zlp`) | `EELSThickness.logRatio` -> `ThicknessMap` | present | TOL | study | `test_eels.py::test_relative_thickness` atol 4e-3 | `testEstimatedThresholdPins`, `testFixedThresholdPins`, `testZeroLossSpectrumRoutePins` (t/lambda 1e-12 absolute, 3 images; automatic SG uses the policy oracle above); `darkLevel` has no exSpy counterpart: it is `estimate_thickness` on `s - level`, held to the same pins with 64 counts added to every channel and `darkLevel: 64` (`testPinsHoldForARaisedImageWithItsDarkLevel`, `DarkLevelTests`); truth: PlantedTruthTests, LineScanTruthTests. Registration: design note eels-slice-1, archived in the suite's private folder |
| `estimate_thickness` with `density` and `lambda` (absolute nm) | `MeanFreePathSource` (`.given`, `.iakoubovskii`, `.givenWithAngularCorrection`) | present | TOL | study | `test_eels.py::test_thickness_mfp`, `_density`, `_density_and_mfp`, `test_threshold*` rtol 3e-3 | `testAbsoluteThicknessPins` (3 routes x 3 lambda sources, 1e-12 times lambda x correction) |
| `utils.eels.iMFP_Iakoubovskii` | `InelasticMeanFreePath.iakoubovskii` | present | TOL | useful | `tests/misc/test_eels.py` (no numeric test of iMFP); the kit pins it itself | `testMeanFreePathAndAngularCorrectionPins` (20 values, 1e-13 relative) |
| `utils.eels.iMFP_angular_correction` | `InelasticMeanFreePath.angularCorrection` | present | TOL | useful | as above | same test (180 values, 1e-13) |
| `utils.eels.iMFP_TPP2M` | none | missing | NO | useful | no numeric test upstream |  |
| `utils.eels.effective_angle` | `EdgeCrossSection.effectiveAngleMrad` (package) | present | TOL | study | no numeric test upstream; `test_gos.py` | EdgePinsTests `testCrossSectionEqualsExSpyOnTheGrid` (1e-14) |

### Deconvolution, extrapolation, dielectric function

| exSpy / HyperSpy | SpectroKit | state | code | priority | upstream tolerance (test file) | evidence |
|---|---|---|---|---|---|---|
| `fourier_log_deconvolution` (add_zlp, crop) | `EELSDeconvolution.fourierLog` | present | TOL | study | none upstream (`test_running` only runs); kit decision: per pixel rtol 1e-7 + atol 1e-7 x max\|pinned\| (`assert_allclose` defaults cannot hold near zero across two FFT libraries); fftSize, tapered channels, channel count exact | DeconvolutionPinsTests `testFourierLogEqualsExSpy` (4 variants, worst 6e-7 of the allowance); EELSDeconvolutionTests `testFourierLogReturnsPlantedSingleScattering` (planted plural scattering returns Z x S / I0 within 0.1 %). Quirk kept: `irfft` returns 2 (m - 1) channels. Noisy dark-subtracted counts (a fifth negative, zero loss cut from the noisy spectrum): `testFourierLogEqualsExSpyOnNoisyNegativeCounts` against exSpy in float64 (SpectroKit#75). DEVIATION, a float32 cube: NumPy 2.5.4 transforms float32 input in float32, so exSpy's own result carries float32 round-off (a few float32 ulps of the largest count; 1.9 times this allowance on a 6.8e8-count synthetic, and the 54 times seen on a real cube); the kit computes in float64 (D16) and the check runs exSpy on the cube cast to float64. Neither exSpy nor the kit checks that the zero loss has the spectrum's energy scale (exSpy `fourier_log_deconvolution` checks only the signal dimension) |
| `fourier_ratio_deconvolution` (fwhm, threshold, both extrapolations) | `EELSDeconvolution.fourierRatio` | present | TOL | study | none upstream; kit tolerance as Fourier-log; fftSize, FWHM (1e-9 eV), tapered channels exact | DeconvolutionPinsTests `testFourierRatioEqualsExSpy` (6 variants, worst 0.11 of the allowance); EELSDeconvolutionTests `testFourierRatioReturnsPlantedEdge` (planted edge within 5 %). Quirks kept: the FFT size comes from the ORIGINAL core-loss length while the FFT input is the extrapolated one; an odd complex size gives an `irfft` one channel short. A pixel with no threshold gets zeros and `noThreshold`. A pixel whose power-law continuation is not finite (exSpy: NaN there, the rest deconvolved) gets zeros and `nonFiniteResult` (`testFourierRatioPixelWithNonFiniteContinuationIsUnavailable`, the other pixels bit-identical); when that pixel is the first and the FWHM is estimated, exSpy is NaN everywhere and the kit throws `noPeakWidth`. exSpy fails for the whole image on a pixel whose power-law window gives r in the hundreds (x^(1-r) underflows, `PowerLaw.estimate_parameters` returns False: `TypeError: cannot unpack non-iterable bool object`; reproduced with a collapsing core-loss tail, SpectroKit#74); the kit gives that pixel a zero continuation and answers it, so on such data parity is checked against exSpy's arithmetic with that rule patched in. A stop at channel 0 sums no elastic intensity: exSpy's I_0 is 0 and its result zeros; the kit keeps the zeros and flags `noThreshold` (SpectroKit#104). As in exSpy, the low loss's energy scale is not checked against the core loss's |
| `optimal_fft_size` (scipy `next_fast_len`, real and complex) | `EELSDeconvolution.optimalFFTSize` | present | EXACT | study | `tests/misc/test_math_tools.py` | DeconvolutionPinsTests `testOptimalFFTSizeEqualsScipy` (217 sizes, both rules) |
| `estimate_peak_width` (factor, FWHM roots of the interpolating cubic spline) | `EELSDeconvolution.peakWidth` | present | TOL | study | `tests/signals/test_signal1d.py` (width allclose) | DeconvolutionPinsTests `testPeakWidthEqualsExSpy` (12 pixels, 1e-9 eV; noise gives nil as exSpy's NaN); EELSDeconvolutionTests `testPeakWidthOfPlantedPeak`. `window` argument not offered |
| `richardson_lucy_deconvolution` (psf, iterations) | `EELSDeconvolution.richardsonLucy` | present | TOL | study | none upstream (`exspy/tests` only checks that it is refused on a non-uniform axis); `assert_allclose` defaults for float64: rtol 1e-7, atol 0, per channel | RichardsonLucyPinsTests `testRichardsonLucyEqualsExSpy` (10 cases: shared and per-pixel PSF, noise-free and Poisson, 0 / 5 / 15 / 40 iterations, flat-topped PSF (first argmax), PSF centre at channel 3, zeros giving NaN; worst 7.7e-8 of the allowance); RichardsonLucyTests (blurred peaks recovered, one iteration by hand, delta PSF and 0 iterations are the identity, refusals). Direct convolutions as numpy (no FFT, no wrap). Needs the PSF to have the spectrum's channel count (exSpy: broadcast error otherwise). A pixel exSpy returns NaN for is zeros with a reason |
| `power_law_extrapolation` (window, size, `fix_neg_r`; BINNED axis only, `add_noise` not offered) | `EELSSpectrumOps.powerLawExtrapolation` | present | TOL | study | `test_eels.py::TestPowerLawExtrapolation` atol 1e-2 against the exact power law; `test_power_law.py` A, r defaults. Kit: A, r rtol 1e-7, the continuation rtol 1e-9 against exSpy. exSpy's two-area estimate is 0.25 % from the exact law on the pinned set (the kit reproduces it); its UNBINNED branch (Simpson, no channel width) is a factor two from the exact law and is not ported. A result past half the machine's memory, or past the caller's `memoryLimit`, is refused by name before it is allocated (NumPy raises MemoryError; SpectroKit#138) | SpectroKitParityTests/SpectrumOpsPinsTests `testPowerLawExtrapolationPins` (4 binned cases incl. `fix_neg_r`); EELSSpectrumOpsTests (a power law continued by itself, `fixNegativeR`, a non-positive window sum is a nil fit) |
| `Signal1D.hanning_taper` (side, channels, offset) | `EELSSpectrumOps.hanningTaper`, `defaultTaperChannels` | present | BIT | useful | no numeric test upstream; exact by construction (`np.hanning`'s own formula) | SpectrumOpsPinsTests `testHanningTaperPins` (6 cases, data 1e-15 relative; default width rule for n = 50 ... 5000); EELSSpectrumOpsTests (window values, slices, offset, Python round) |
| `kramers_kronig_analysis`; `DielectricFunction.get_number_of_effective_electrons`, `get_electron_energy_loss_spectrum`; `utils.eels.eels_constant_dielectric` | none | missing | NO | study | `test_kramers_kronig_transform.py` rtol 0.01 (dielectric function, thickness), rtol 1e-6 (Bethe sum rule) |  |
| `spikes_diagnosis`, `spikes_removal_tool`, `EELSSpectrum.plot`, `LazyEELSSpectrum` | none | not planned | NP | not planned: interactive or plotting; spikes_diagnosis is a histogram of derivatives (not on any path) | `test_eels.py::test_spikes_diagnosis` allclose defaults |  |
| `EELSSpectrum.rebin`, `vacuum_mask` | none | missing | NO | useful | `test_eels.py::test_rebin_*`, `test_vacuum_mask_*` (exact) |  |
| `estimate_single_scattering` | not in exSpy at the pin (`grep` finds nothing); Fourier-log is the pinned single-scattering route | missing | NO | useful | none |  |

### Model, edge component, GOS

| exSpy / HyperSpy | SpectroKit | state | code | priority | upstream tolerance (test file) | evidence |
|---|---|---|---|---|---|---|
| `create_model`, `EELSModel.fit(kind="smart")` (power-law background + dft edges, twins, low-loss convolution of the edges, `start_energy`) | `EELSModelFit.fit`, `EELSModelResult.modelCurve(pixel:)` | present | DEV | study | none upstream for `fit`; kit decision: intensities within rtol 1e-3 of exSpy's converged values, model curve within 1e-4 of its maximum | ModelPinsTests `testSmartFitEqualsExSpy` (5 images, noise-free and Poisson-noisy, K and L, two masters, convolved: intensities 3e-5, curve 5e-6 of the maximum measured); EELSModelFitTests `testFitRecoversPlantedIntensities` (planted intensities 5e-4, noise-free 1e-9). DEVIATION: variable projection (NNLS for A and the intensities, grid + Brent for r in [0, 10]) instead of exSpy's LM, which stops 1e-4 short; only the last cascade stage is solved (the whole range, last channel left out, as exSpy). Twins by element and family (exSpy: by element). An edge onset outside the fit range is refused (exSpy turns one below the range into background). Not offered: fine structure, free onset energy, `append`/`remove`/`enable`/`disable`/`fix`/`free`, other background components |
| `EELSModel.two_area_background_estimation`, `fit_background`, `quantify` | `EELSModelFit.twoAreaBackground`, `.fitBackground`, `EELSModelResult.quantifyText(pixel:)` | present | TOL | study | `test_eelsmodel.py::test_two_area_powerlaw_estimation_*` allclose defaults; `test_quantify` text | ModelPinsTests `testTwoAreaBackgroundEqualsExSpy` (A, r 1e-7), `testFitBackgroundEqualsExSpy` (noise-free 1e-6; noisy: r 0.02, A 10 %: A and r trade off along a valley exSpy's LM leaves early), the quantify lines in `testSmartFitEqualsExSpy`. `resolve_fine_structure`, `remove_fine_structure_data` and the fine-structure switches: none, missing |
| `Model1D.fit(optimizer="lstsq")` on the EELS model with the power-law exponent fixed (the multiple linear least squares; `p_std` from `_calculate_covariance`; `set_signal_range`) | `EELSMLLS.fit`, `EELSMLLSResult.modelCurve(pixel:)`, `EELSQuantification.composition(_: EELSMLLSResult, ...)` | present | TOL | study | `exspy/tests/models/test_linear_model.py::test_convolved_and_std_error` (lstsq against LM, `assert_allclose` defaults on values and `p_std`); the same defaults here, rtol 1e-7 | MLLSPinsTests `testMLLSEqualsHyperSpyLstsq` (14 runs: Fe L twin, C N O K, Fe + Cu two masters, Fe L with the low-loss convolution; whole axis and an explicit window; exponent planted or from the two-area estimate; A, intensities, `p_std`, RSS, dof, window indices, curve: worst 1.1e-4 of the allowance; the noise-free planted-exponent run, whose residual is rounding noise, compared at the noise floor: RSS < 1e-20 of the data's sum of squares, standard error < 1e-9 of the amplitude); EELSMLLSTests (planted recovery, errors against the scatter of 300 Gaussian-noise realisations within 12 %, badly scaled columns, references, window, refusals, masks, composition). DEVIATIONS: columns scaled to unit length (numpy's `lstsq(rcond=None)` drops the power law for a low loss of area 1e6); a singular design is `.fitFailed` (HyperSpy: `LinAlgError`); the unconstrained fit can return a negative intensity (as `lstsq`); its composition counts an amount at or below zero as not detected (0 at% and 0 wt%, `notDetected`) and normalises the others, a kit decision consistent with the non-negative model fit (exSpy has no EELS composition; its EDS Cliff-Lorimer passes a negative line through as a negative fraction once two lines exceed its 0.1 floor) (`testCompositionWithNegativeAbsentElementKeepsTheOthers`). The standard errors assume constant variance (HyperSpy's too): on Poisson data they overstate the background's amplitude error (7x on the pinned Fe L spectrum). Reference shapes (`references`) have no HyperSpy counterpart pinned (planted truth only). Not offered: weights, `ols` / `nnls` / `ridge`, a free exponent (that is `EELSModelFit.fit`) |
| (kit) `EELSQuantification.composition`, `LowLossSpectrumImage.sum(mask:)`, `CoreLossSpectrumImage.sum(mask:)` | same | present | NP | study | not in exSpy (macTEM design 2.3): at% and wt% from the master intensities with exSpy's atomic weights (`QuantElementData`, the EDS side's table; before, eight elements typed by hand); the masked-in spectra added channel by channel | EELSModelFitTests `testCompositionFromFittedIntensities`, `testRegionSumAndItsFit`; `EELSCompositionTests` (planted YAlO₃; every element with a bundled edge has a mass) |
| `EELSCLEdge.function` (energy-differential cross section, dft GOS, K shell) | `EELSEdgeQuantification.differentialCrossSection` (public), `EdgeCrossSection` (package) | present | TOL | study | `tests/components/test_eels_cl_edge.py` rtol 5e-7 (model restore); GOS values exact tables | EdgePinsTests `testCrossSectionEqualsExSpyOnTheGrid` (192 cases x 3 scales x 4 widths: cross section 1e-10 bound, 7e-16 measured), `testSplineAndQLimitsEqualExSpy`; second oracle `testCrossSectionWithinThreePercentOfPyEELSMODEL` (72 cases). The 17 task-16 edges (K of Mg, Al, Si; L1, L2, L3 of Mg, Al, Si, Fe, Cu; Al as the combined L2,3): EdgeTablePinsTests `testBundledTablesAreBitExact` (table sha256, float32 bytes) and `testNewEdgesEqualExSpy` (2 settings each; angle 0, qint 5e-16, function 6e-16 measured against the 1e-14 / 1e-12 / 1e-10 bounds). Every other K, L and M edge exSpy builds with the dft GOS (0.12.0: 383 edges from 231 tables, the pack `dft-gos-tables.bin`): EdgePackPinsTests `testBundledTablesAreBitExact` (all 231 tables, sha256) and `testOneEdgePerShellEqualsExSpy` (B K; Ti L1, L2, L3; Zr M2, M3; Ba M4, M5; 2 settings each: angle 0, qint 3e-16, function 6e-16 measured). Registration: design note eels-slice-2, archived in the suite's private folder |
| `EELSCLEdge` with `GOS="Hartree-Slater"` | none | not planned | NP | not planned: Gatan's Hartree-Slater tables are never shipped | `tests/misc/test_gos.py::test_hartree_slater_gos` | Gatan's tables are never shipped (design note eels-slice-2, section 1, archived in the suite's private folder) |
| `EELSCLEdge` with `GOS="hydrogenic"` | none | missing | NO | useful | `test_eelsmodel.py::test_gos_hydrogenic`, `tests/misc/test_gos.py` (errors for M shells) |  |
| `EELSCLEdge` with the Dirac GOS (`Dirac_GOS_compact.gosh`) | none; its C K cross section is a pins-script diagnostic | missing | NO | useful | `test_eelsmodel.py::test_gos_gosh_dirac`, `test_eels_cl_edge.py` rtol 5e-7 | design note eels-slice-2, section 4.4, archived in the suite's private folder |
| `EELSCLEdge` fine structure (spline, Gaussians); `fine_structure_*` (the M edges and every element's K and L edges are present since 0.12.0, row above) | none | missing | NO | study | `test_eelsmodel.py::test_fine_structure_*` (structure), `test_jacobian_convolved` 6 decimals |  |
| `EELSArctan`, `DoublePowerLaw`, `Vignetting`, `VolumePlasmonDrude` | none | missing | NO | useful | `test_EELSarctan.py`, `test_double_power_law.py` allclose defaults, `test_volume_plasmon_drude.py` rtol 1e-6 |  |
| `SEE`, `PESCoreLineShape`, `PESVoigt` | none | not planned | NP | not planned: photoelectron and secondary-electron components, not EELS | `test_pes_*.py` |  |
| `exspy.data` EELS datasets, `eelsdb` | none | not planned | NP | not planned: network database and bundled datasets | `tests/data/test_eelsdb.py` |  |

## SEM-EDS (exspy's window path)

The window path of one SEM spectrum as Electron Microscopy Studio ran it in its own `SEMEDSLines` until SpectroKit#131 merged it
here: `EDSWindowPath` (public) over the kit's own line table, windows, channel rule and Cliff-Lorimer, so there is one
implementation. References: the app's bundles `m7/eds-lines-tm002` (its figure F16) and `m7/eds-quant-tm002` (F17, with exspy's
element table as its `db_` arrays), written by the app's `tools/parity/sem/emit.py` (exspy 0.3.2, HyperSpy 2.5.0) on the BAM TM002
spectrum and copied byte for byte with their input into `Tests/SpectroEDXTests/Fixtures/sem` (equal sha256); tests in
SpectroEDXTests/SEMEDSParityTests. The tolerances are the app's rows, unchanged. Line width: Fiori and Newbury 1978; k-factor ratio:
Cliff and Lorimer 1975. This table is not part of the seven-column count above; the rows it touches there are named in them.

| Function | Reference | Test | Tolerance | Notes |
|---|---|---|---|---|
| `XRayLines.all`, `XRayLines.line(_:)`, `QuantElementData` | `exspy._misc.elements.elements` (the app's `XrayLineDatabase`) | `testTheAppsLineTableIsTheKits` | exact | all 947 lines (energy, weight, Z) and 95 elements (Z, atomic weight) equal; no line in one table that the other lacks; Li, Np, Pu and Am have no lines in either. The difference is in the choice, not the table: `lines(of:)` gives H and He no line (the DEVIATION in `XRayLines`) |
| `EDSWindowPath.lines(forElements:axis:beamEnergyKeV:)` | `EDSSpectrum._get_lines_from_elements` (`add_lines()`) | `testFigureF16…`, `testLinesFollowTheBeamEnergy…` | exact | Kα/Lα/Mα in range, the first below half the beam energy; an element without lines adds none (exspy raises); H and He add none where exspy adds `H_Ka`, `He_Ka` |
| `EDSWindowPath.linesInSpectralRange` | `_get_xray_lines_in_spectral_range` | `testRangeAndRefusals` | exact | strictly inside (axis low, min(axis high, beam)); the rest in order |
| `XRayLines.fwhm(resolutionMnKaEV:atEnergy:)` | `get_FWHM_at_Energy` | `testFigureF17…` | rtol 1e-7 | keV; nil (a thrown `SpectralLineError.widthUndefined` in the windows) where exspy's `math.sqrt` raises |
| `EDSWindowPath.integrationWindows`, `.backgroundWindows` | `estimate_integration_windows`, `estimate_background_windows` | `testFigureF16…`, `testDefaultBackgroundWindows…` | rtol 1e-7 | exspy's in-place merge of overlapping windows (`BackgroundWindows.merge`): with (5, 2) on TM002 every line takes C Kα's left window |
| `EnergyAxis.index(of:)`, `.channelRange(from:to:)` (package) | HyperSpy `UniformDataAxis.value2index`, `_get_array_slices` | `testChannelRoundingIsHyperSpys` | exact | the same rule as the app's: truncation at 1e-12 channels, half a channel towards zero at a non-negative energy and away from zero at a negative one; a NaN edge throws `notANumber` (wrapped as `WindowIntensityError.axis`), where the app's rule and eXSpy 0.3.2 clamp a NaN integration edge to the axis end (eXSpy raises on a NaN background edge) |
| `EDSWindowPath.intensities` | `get_lines_intensity` | `testFigureF16…`, `testExspyDocstringIntensities` | rtol 1e-7 (measured bit-equal) | Double counts, the channels of `WindowIntensity.resolve`; equal to the kit's integer sums on TM002. A window off the axis throws where HyperSpy raises; a window narrower than one channel sums no channel, as exspy's slice does (the app refused it) |
| `EDSWindowPath.cliffLorimer(intensities:kFactors:singleLine:)`, `EDXQuantification.weightToAtomic` | `quantification_cliff_lorimer` (× 100), `material.weight_to_atomic` | `testFigureF17…`, `testCliffLorimerFloor…` | rtol 1e-7 | no absorption correction. Two named routes: `.exspyHundredPercent` is exspy's raw arithmetic, the one F17 pins (one line above the 0.1-count floor is 100 %, none gives zeros); `.refuse`, the kit's default everywhere (`EDXQuantification.quantify`), throws `needTwoLines` there. On TM002 both, and `EDXQuantification.quantify`, give F17's numbers |
| `EDSWindowPath.Conditions`, `.takeOffAngleDeg` | `get_take_off_angle` / `take_off_angle`, `EDSConfig` defaults | `testTM002Conditions…`, `testConditionsTakeExspysDefaults` | rtol 1e-7 | exspy's defaults (130 eV, 35°, 0°, 0°) for what a file leaves out; `EDXQuantification.takeOffAngle` keeps its own rule (every angle stated) |

## Shared numerics (HyperSpy, SciPy, NumPy) that the rows above stand on

| exSpy / HyperSpy | SpectroKit | state | code | priority | upstream tolerance (test file) | evidence |
|---|---|---|---|---|---|---|
| HyperSpy `value2index` (half-towards-zero rounding after a 1e-12 truncation) | `EnergyAxis.index(of:)` | present | BIT | study | HyperSpy `tests/axes/test_axes_manager.py` value2index (exact indices) | AxisGateTests `testE2ValueToIndexEqualsHyperSpyOnTheWholeGrid` (12 573 cases, 3 that raise), `testValue2IndexMatchesHyperspy` (544) |
| HyperSpy axis slices (`isig[a:b]`) | `EnergyAxis.channelRange` | present | BIT | study | HyperSpy axis-slice tests (exact) | `testE2SlicesEqualHyperSpyArraySlices` (52), `testSliceSemanticsMatchHyperspy` |
| HyperSpy `value_range_to_indices` | `EELSAxis.valueRangeToIndices` | present | NOPIN | study | HyperSpy `value_range_to_indices` tests (exact) | AxisRulesTests `testValueRangeToIndicesFollowsHyperSpysFourConditions`: hand-derived from the source, no HyperSpy run compared |
| `scipy.signal.savgol_filter(deriv=1, mode="interp")` as `smooth_savitzky_golay(differential_order=1)` | `SavitzkyGolay` (package) | present | TOL | study | SciPy `test_savitzky_golay.py` (allclose defaults) | LAPACK SVD coefficients and edge fits, as SciPy. Unchanged SciPy fixture: coefficients within 1e-13 times coefficient L1; derivatives within 1e-12 times input peak times coefficient L1 (cancellation-scaled absolute error). Supplied-coefficient interior/convolution tests remain bit exact. Edge values alone and in an image agree within the same bound (dgelsd's bits depend on the number of right-hand sides). Legacy test names containing “BitIdentical” are retained for continuity; their comments state the current bounds. |
| `numpy.gradient` | `NumpyGradient` | present | BIT | study | NumPy tests (exact) | SavitzkyGolayPortTests `testGradientIsBitExact` |
| NumPy pairwise sum | `NumpySum` | present | BIT | study | NumPy tests (exact) | AxisRulesTests `testPairwiseSumEqualsNumpysSum` (bit patterns, 11 lengths) |
| `scipy.interpolate.make_interp_spline(k=3)` | `InterpolatingSpline` | present | TOL | study | SciPy `test_bsplines.py` (allclose defaults) | `testSplineAndQLimitsEqualExSpy` (knots equal, coefficients 1e-10) |
| `scipy.integrate.simpson` | `ScipySimpson` | present | TOL | study | SciPy `test_quadrature.py` (allclose defaults) | `testCrossSectionEqualsExSpyOnTheGrid` (q integral 1e-12) |
| HyperSpy `PowerLaw.estimate_parameters` (two-area) and `remove_background(fast=True)` | `PowerLawWindow`, `PowerLawFit` | present | TOL | study | HyperSpy `tests/component/test_power_law.py` (allclose defaults) | `testRatioMethodEqualsExSpyOnThePlantedImages` (window indices and energies equal; I1, I2, r, A, background 1e-12). A pixel whose window sum is not positive is nil with a reason where HyperSpy gives `nan_to_num`; a window not inside the axis is refused where HyperSpy clamps (design note eels-slice-2, archived in the suite's private folder, amendments) |
| `scipy.optimize.nnls` | `LeastSquaresFit.solve(nonNegative:)` | present | TOL | study | SciPy `test_nnls.py` (allclose defaults) | `testNNLSMatchesScipyAndDiffersFromUnbounded` (1e-8) |
| HyperSpy `find_peaks1D_ohaver` | none (pins used as an independent check of the proposer) | missing | NO | useful | HyperSpy `tests/signals/test_find_peaks1D_ohaver.py` (exact peak positions) | PeakGateTests `testP3PeakFinderIsTheRegisteredIndependentEye` |
| Continuum Si dead-layer term: no Python counterpart (eXSpy models no detector efficiency); the factor exp(-mu_Si rho t) is the dead-layer term of `SDDEfficiency` (EPQ); validation: none | `ContinuumDeadLayer`, `FitPolicy.continuumDeadLayer`, `PooledQuantification.continuumDeadLayerMicrons` | present | NO | useful | none (no reference; planted truth only) | `ContinuumDeadLayerTests` on `eds-dead-layer-truth.json` (`tools/edx-sim/dead_layer_sim.py`, 0.3 µm): the transmission equals the SDD model's factor (1e-12) and the simulator's (1e-9); a typed thickness reduces the dead layer Si shift (+148 counts, 2.2 sigma, to -63, 0.9 sigma); Si within the planted tolerance off, typed and fitted; the fitted thickness is not neutral on the pool without a dead layer (0.21 µm, Si -2.3 sigma), so off by default |
| Line shape with tail: no Python counterpart (exSpy fits Gaussians); the formula is PyMca's Hypermet short tail; validation: none until measured on a standard | `LineTail`, `FitSettings.lineTail`, `FitPolicy.lineTail`, `TailEstimate.measure` | present | NO | useful | none (no reference; planted truth only) | `LineTailTests` (a planted tail: the tail model reads Mg within 1 % and closer than the Gaussian; `measure` finds f and beta; a tiny slope stays finite) |

## Errors that grow with a bad fit

HyperSpy multiplies the variance of every least-squares parameter by the residual sum of squares over the degrees of freedom
(`BaseModel._calculate_parameter_std`, `_calculate_covariance`, 2.4.0), so its errors grow with the misfit. exSpy's window
quantification gives no error at all. For Gatan's DigitalMicrograph no published formula was found (28 Dec 2026), so nothing is claimed
to match it. The kit does what HyperSpy does, in three places: the MLLS fit (always did, equal to HyperSpy's `p_std`), the net counts of an
EDS fit by least squares and everything computed from them (`PooledQuantification.Row.misfitFactor`), and the EELS edge with its own windows
(`EdgeIntensityPixel.intensityStd`, with `signalChi2` and `backgroundChi2`). Two departures in the last two: a χ²ᵣ below 1 does not shrink the
error (the counts' Poisson variance is known), and an EDS line also takes the χ²ᵣ of the channels around it (1.5 FWHM either side) where
chance does not explain it (once in 1000 lines), because one missing line is lost in the average over a whole spectrum. And one addition, which
every default EDS fit uses: the maximum-likelihood fit is scaled by its reduced deviance, where HyperSpy scales no maximum-likelihood fit. The
deviance of a right model is not always 1 per channel: a channel with 1 to 2 expected counts gives about 1.15, and a whole weak spectrum
(20 counts per channel on average, most channels far below) 1.1. So the reduced deviance is first divided by that of a right fit
(`PooledQuantifier.rightDeviance`, never below 1), here and where the sum peak is tested.

**The rule has a limit.** It takes the misfit as random from channel to channel. A missing peak is not: with one planted on O K the
intensity is 40 % off and the error says 6 % (2 % and 0.2 % before, by dose), and an unlisted EDS line beside Mg Kα gives 13805 ± 3774
counts where 96 are planted (the default fit with the energy axis locked; by least squares with the split continuum, the axis locked too, 8440 ± 2995). Sixteen noisy repeats of the EDS room's picture spectrum (EMSuiteUI), whose planted Mg line is wider than the detector's:
Mg reads 9508 of 10111 counts, scatter 108, counting error 105, enlarged error 459. So the larger error is not the scatter of repeats; it is the
size of the misfit, and here it still falls short of the 603 counts the value is off. So the result also says in words that the value can be off by more than its error, to be shown with the
number. EDS (`PooledQuantification.warnings`): from an enlargement of 1.2 on. EELS (`EELSModelResult.fitWarnings(pixel:edge:)`,
`signalMisfit`, `backgroundMisfit`): when a window's χ² is one that a right model reaches once in 1000 times, per channel or summed over 8
blocks of channels; on the signal window the error of the extrapolated background is part of the right model. Counted on planted EELS
spectra: a broad bump that puts O K 34 % off is caught in 38 of 40, a peak under the background window and a sharp peak at few counts in
40 of 40; the right model is warned about in at most 3 of 1000 per window (C, N, O, Al K, Ni and Cu L3, the last two with the short
background windows that a neighbouring edge leaves). At few counts noise can drive the exponent onto a bound; the error then leaves the
slope out and is too small, which has its own sentence, naming the edge (`exponentAtBound(pixel:edge:)`). A background window in
which the fit finds no background, empty or with counts that add up to nothing, gets one too when its edge has counts: nothing is taken
off there, and the error holds little or nothing for it. A pixel without counts gets none. A fault that looks
like background or like the edge itself cannot be seen in χ² and gets no warning. The MLLS fit has the enlarged error but no warning of
its own. Tests: `DemoEDXPoolTests.aWrongModelHasALargeSigma`, `aModestFaultIsWarnedAbout`, `EdgeWindowsTests.testAWrongModelHasALargeSigma`,
`testTheWarningFindsWrongModelsAndLeavesRightOnesAlone`, `testAnEmptyBackgroundWindowUnderAnEdgeIsNamed`,
`testOneSentenceForBothWindowsOfAnEdge`, `DemoEDXPoolTests.aRightFitOfFewCountsKeepsItsErrors`; for the right model the scatter test (`testIntensityStdMatchesTheScatter`) holds as before.

## How far the EELS cross sections may be off

The error on an EELS intensity is the fit's alone. An at% or a ratio also carries the error of the computed cross sections, which is
often larger. `EELSCrossSectionUncertainty` gives it apart: 5 % for a K edge, 15 % for an L edge, so 7 % on a ratio of two K edges and
16 % on K to L; nothing for M edges, where the source says "even greater" and gives no figure. Source: Craven et al., Ultramicroscopy
170 (2016) 113 (doi:10.1016/j.ultramic.2016.08.012), introduction and conclusions, after Egerton's book. That paper measured its own
carbides and nitrides closer than that (ratios of 0.98 to 1.02 to Hartree-Slater), and Egerton (J. Res. NBS 93 (1988) 372) gives about
10 % for hydrogenic K edges. The figures are for those cross sections, not for the dft table used here, and nothing here was measured.

## Oxides: the density in the EDS absorption correction

exSpy's mass thickness takes the weight mean of the element densities, O, N, F and Cl as gases: MgO comes out at 1.08 g/cm³ instead of
3.58. On planted 100 nm films exSpy's rule then reads Mg 51.8 at% in MgO (truth 50), Al 42.3 in Al₂O₃ (40), O 64.9 in SiO₂ (66.7),
O 62.4 in TiO₂ (66.7), O 51.7 in SrTiO₃ (60), N 52.1 in Si₃N₄ (57.1); with the compound's density typed every one is right. The rule stays
the default because it is exSpy's; a density is typed (SpectroKit#62), and an oxide without one is warned about. The correction is that
of a flat film. The real MgO particle of the issue reads Mg 48.5 at% without correction, 47.7 with exSpy's rule and about 46.2 with
3.58 g/cm³ (truth 50): there the right density moves the value further away. X-rays also leave a compact particle through its sides, and
the k-factor there is computed, not measured; which of the two it is has not been shown.

## The background under the lines

The default background is `.flexible` (SpectroKit#60): Kramers' law times a penalised cubic B-spline with non-negative coefficients
(`FlexibleContinuum`), fitted with the lines by Poisson maximum likelihood. Its stiffness is set by one rule, the same for every specimen: one
degree of freedom in four line widths or in a quarter of the energy, whichever is wider. **It is the kit's own, not exSpy's.** exSpy's model
fit uses a sixth-order polynomial over the whole axis; it stays as `.wholeRangePolynomial6` with `.leastSquares`, pinned against exSpy as before.
exSpy's way out of a bad background is `fit_background()`, which fits the polynomial again to the channels without lines; that and the
window method need channels free of lines beside the weak one, which Mg beside Al does not have. A physical continuum with the specimen's
absorption (espm, Teurtrie et al., Ultramicroscopy 249 (2023) 113719) needs the composition, the thickness and the detector's window; the kit does not know these before the fit.

What was compared (Python on the public files, and the kit on Linux). The error is that of the background at the place of a line that is weak or absent, as a
share of the background there (rms), against a line drawn through the channels either side:

| | exSpy's polynomial, least squares | the default |
|---|---|---|
| under Mg Kα, 18 measured thin films with little or no Mg beside Al | 48 % | 5.6 % |
| line places from 0.9 to 2 keV, spectra used while choosing | 24 % | 3.9 % |
| the same, spectra held out | 17.5 % | 4.8 % |
| Mg Kα in four simulated Al alloy pools (L5, M_A, M_matrix, absorption-truth), noise-free, every element listed, energy axis locked | +73 to +77 % | −6 to +2 % |
| the same with the axis refined, as a quantification runs unless told otherwise | +77 to +82 % | −4 to +4 % |
| M_matrix with its little Ga not listed: axis locked, refined | +72, +77 % | −14, −12 % |
| Ti Kα in the Al-free simulated spectrum (`eds-realistic-l-sim`, planted 3000) | 3594 | 2903 to 3149 in five noisy repeats, mean 3009 ± 115 |

The files. The 18 films: Murchison and Murray (doi:10.5281/zenodo.18257968, six maps), a formose experiment (22163080, one), coated LiNbO₃ particles
(7533786, three; 19365366, seven) and lunar apatite (8403583, one). Also used while choosing: more maps of these, a quenched silicate-sulfide melt (12169536), bulk
Al and Ti standards at 20 kV (20925501) and coated titania at 10 kV (4986420). Held out: six more maps of the melt and exSpy's FePt and TM002 examples.

What this does not show. The 18 films come from five data sets, the local line is itself a smooth curve, and no thin film of pure Al
was tested; nor were SEM spectra below 10 kV; a bulk pure Al spectrum reads a false Mg of 8 % of the background there with the default, 85 % with the polynomial. A little Si above much Al stays
9 to 11 % low in the four pools (polynomial 11 to 14 %, every element listed). A line that nobody listed is partly taken up by the smooth curve: of 3000 counts of Si left out, 35 %
in the channels of the line (one FWHM either side; polynomial 8 %). The unlisted-line check still names it, because it looks with the empirical continuum. The fit ends at 95 % of the beam energy, as Kramers' law is
zero at the beam energy. With least squares in place of maximum likelihood the same background reads Mg 26 to 37 % too low with the
axis locked and 3 to 17 % with it refined (every element listed): the two belong together.
Over the six pools of `SmoothBackgroundTests` (3960 channels, one run each on a Linux machine) a fit takes 0.8 to 2.6 s with the energy axis refined, where the
polynomial takes 0.3 to 0.7 s and the continuum with the Al edge 0.7 to 1.3 s; with the axis locked 0.4 to 1.4 s against 0.1 to 0.2 s. On the Mac the new default is the
faster one: 111 ms for 3 elements and 164 ms for 8 (2048 channels, axis refined, median of 15), where the polynomial with least squares takes 147 and 268 ms.
Tests: `SmoothBackgroundTests`, `DefaultBackgroundTests`, `SpectroscopyFitRangeTests.testP1cTheDefaultFitReadsTiRight` and
`testAForgottenLineGoesPartlyIntoTheBackground`.

## The proposer's background

Auto ID (`ElementProposer` through `FitSettings.standard`) keeps the empirical continuum split at the Al K edge, for every specimen, although the
quantification left it. The question was whether an edge made for Al harms specimens without Al (SpectroKit#160). exSpy proposes no elements, so
there is no reference to follow; it was measured, on Linux, with the axis refined as the EDS room does it. "Wrong" is an element the proposer
adds (tier proposed) that the specimen does not hold; "right" counts the elements added that are, or may well be, in it.

| background of the proposer's fit | wrong, 111 simulated spectra without Al | wrong, 27 with Al | wrong, 32 public measured spectra | right, the same 32 |
|---|---|---|---|---|
| split at Al K, orders 9 and 5 (shipped) | **21** | **1** | **15** | **196** |
| one piece, order 9 | 42 | 8 | 31 | 175 |
| one piece, order 14 | 36 | 6 | 26 | 177 |
| the quantification's smooth curve | 46 | 3 | 26 | 193 |

So it stays: it names the fewest wrong elements in total, though not for every specimen. In the Fe-Pt film at 1e7 counts it names P, S, Ga, F and Ni and misses Fe, Cu and
Pt, where one piece of order 14 finds Fe and Cu and adds nothing wrong; in Bi₂Te₃ and LiNbO₃ from 1e6 counts it adds one or two elements that another background does not.
Taking the better fit of the split and of order 14 (the lower reduced χ²) gives 16, 2, 15 and 198 for twice the time, too small a gain to change it on these spectra. The
smooth curve is the worst on the simulated specimens without Al: before any element is on the list it follows crowded L lines (CeO₂, lead zirconate titanate, BaTiO₃, Bi₂Te₃), and the
elements under them are not found. Among the elements shown only as possible the order turns round: the shipped background shows the most that are not there, 734, 188 and
449 in the three sets, the smooth curve 632, 148 and 393.

The simulated spectra are 46 specimens at 1e5, 1e6 and 1e7 counts (`tools/edx-sim/specimens_sim.py --all`: films at 200 kV and bulk at 10 to 20 kV). The
measured ones are the public files of the section above without FePt and TM002; which elements belong there was judged from the records' descriptions, with room
for contamination and holder. What this does not show: the thresholds of the identification loop were chosen with the shipped background, and an
edge at the specimen's own elements was not tried, because none is known before the first fit.
Test: `ProposerWithoutAluminiumTests` (nine of the simulated specimens on which the shipped background is right; each of the other three fails on at least one of them).

## The reference element

With no reference named, the ratio column and the k-factors are taken against the element with the largest net counts (SpectroKit#161); before, against Al wherever
Al was quantified. The at% do not depend on it. With computed k-factors their errors do: the reference carries no k-factor uncertainty of its own, the others 20 % each, so with a trace of
Al as everybody's reference both Fe and Cr of a steel carried one. In a planted steel (18.7 at% Cr) the error of Cr was 3.1 at% without Al on the list and
4.1 with it; now it is 3.1 in both. A method recorded before has no `referenceRule` and replays against Al.
Tests: `QuantificationPolicyTests.testATraceOfAluminiumLeavesTheOtherErrorsAlone`, `testAMethodRecordedBeforeTheRuleReplaysAgainstAl`.

## A weak line below a strong one: Mg beside Al

On the simulated AlMgSi pools (Mg 0.6 at%, Al Kα about 300 times stronger, no noise, energy axis locked) Mg Kα reads 6 % too low to 2 % too high with the default when every
element in the pool is listed (14 % too low on the matrix map without its Ga). With exSpy's polynomial it reads 70 to 77 % too high, 59 to 64 % with
a measured tail, and with the continuum split at the Al K edge 13 to 43 % too low, Ga listed or not. χ²ᵣ of the whole fit hardly shows it, so those two backgrounds always warn about a quantified line within 4 FWHM below a line at least 50
times stronger. The default warns only where 6 % of the background under the line is more than the line's σ, and says how many counts that is.
With a calibrated tail and the split continuum every pool is right to 5 % but the matrix map (-14 %): that pool holds a
little Ga (138 counts of Lα at 1.10 keV), and with Ga in the fit it is right to 5 % too.

## Readers

Opening a file is not SpectroKit's job. The readers, and parity with RosettaSciIO, live in FormatoKit (`FormatoDM` for Gatan
`.dm3` / `.dm4`, `FormatoEMD` for Velox `.emd`); SpectroKit depends on it at an exact tag. `SpectrumImageOpener` in
`SpectroCore` calls them for a Velox EDS stream and a GMS `.dm4` EDS spectrum image. What SpectroKit still tests at that seam,
with RosettaSciIO's rules as the reference: counts (CountsGateTests, 8 public files and planted streams equal an independent
decode), the energy axis (AxisGateTests `testE1*`, exactly equal to RosettaSciIO's rule on 8 public files and the planted
headers), and the opener (SpectrumImageOpeningTests `testTheDM4EDSDecodeMatchesTheTruthPerRecipe`). RosettaSciIO's own Velox EDS
loader was never run as an oracle (its `sparse` dependency is not installed in the reference environment).

## In SpectroKit with no exSpy counterpart

Not parity items, listed so nobody looks for a pin: the EELS edge proposer (`EELSEdgeProposer`, SpectroKit#87: onsets above a power law, named from
exSpy's table within exSpy's 10 eV window; tests `EELSEdgeProposerTests`: 82 of 82 planted major edges found and 77 named first, nothing proposed on
200 bare noisy backgrounds, ten public spectra; two thresholds, significance 10 and 4 eV, were set after looking at those public
spectra, so they are no independent check; on four magnetite files whose axis is 20 eV and more off it says the axis looks wrong, and
names can be wrong there), the element proposer (the identification loop of docs/design/auto-id-tem.md, written
from Newbury and Ritchie's published method with AutoEMX's documented defaults: `IdentificationThresholds`, every default as published;
departures stated there: the weighted fit inside the loop, the choice by the gain at the peak, the confirmation line as a residual peak
within one σ, the overlap check not yet; Currie detection limit on the fit's own null variance),
Currie and Garwood counting statistics and sigma propagation, pooled quantification with computed k-factors (Bote-Salvat
cross sections, Krause fluorescence yields, an EPQ detector efficiency), the four-detector absorption geometry, the empirical
continuum with an Al K-edge step (a choice, `.empiricalWithAlEdge`; the proposer's fit; not the quantification's default since SpectroKit#156), Poisson maximum-likelihood and reference shapes in the fit, the unlisted-line check, the
fit-range sensitivity check, and, in EELS, the ratio-method areal density (`EELSEdgeQuantification.ratioMethod`, Egerton's
ratio method on exSpy's GOS), which exSpy does not have as a function.

The regularized incomplete gamma behind the Garwood intervals and the gamma quantiles (`IncompleteGamma`, Numerical Recipes 6.2)
grows its term cap with √a and returns NaN rather than a truncated sum; for a ≥ 10 its prefactor is written about x = a with
Stirling's series. It matches a 40-digit mpmath series to 1e-10 relative up to a = 1e6 (SciPy's `gammainc` agrees to 1e-15 up to
a = 1e5 and is itself 6e-7 off at a = 1e6, x = a − 6√a); before SpectroKit#104 the 500-term cap left it 11 % low at a = 1e5
(`SilentSolverFailureTests`).

The proposer's confirmation-line rule (R4, `ProposerPolicy.familyConsistency`; its downward form `downwardFamilyMinimumZ`, opt-in) and its sum-peak plausibility bound
(`sumPeakFraction`): no Python counterpart;
the bounds are physics (`familyOvervoltage` 2, `sumPeakFraction` 1, not measured cuts), `validation: "none"`; tests `FamilyConsistencyTests`, `DownwardFamilyTests` and
`IdentificationLoopTests` on planted spectra, `RealFileAutoIDTests` (opt-in) on three measured files. The identification fit's Kβ weights are
NIST EPQ's (`EDSLineWeights.epqK`), not eXSpy's; the quantification fit keeps eXSpy's by default (`FitPolicy.lineWeights`), so no parity row moves.
Two near misses are shown as possible, never proposed (SpectroKit#124): carbon below the lowest tested line (0.45 keV) is measured
once with the settled model and is possible at or above L_D, and a sum-peak question whose element has another line family at or
above L_D off every pile-up energy is possible. No Python counterpart; `validation: "none"`; tests `NearMissTests` on planted spectra.

The quantification fit's line-weight table (`FitPolicy.lineWeights`, `FitSettings.lineWeights`): `.exspy` (default, the parity
path: every exSpy parity row is unchanged) or `.epq` (opt-in, NIST EPQ's Kβ/Kα for the K families: Al 0.0315, Mg 0.0174, Si 0.0571
against exSpy's 0.0132, 0.01, 0.0278). No Python counterpart for `.epq`; `validation: "none"`. Measured on the public Leeds
standards (DOI 10.5518/1826): the EPQ tie fits the pure-Al wedge better (chi2/n over 0.8-2.6 keV 3.15 to 2.51) and Mg Kβ on MgO
better (chi2/n 1.2-1.4 keV 8.01 to 6.55), but EPQ's Si Kβ worsens MgO at 1.78-1.95 keV (chi2/n 6.79 to 12.87), so the default
stays `.exspy`. The synthetic generators plant either table (`EDX_SIM_KBETA`, default `epq`; the committed fixtures use `exspy`);
tests `LineWeightTableTests` on planted spectra.

The continuum's step at an edge (`FitPolicy.continuumEdgeStep`): `.broadened` (default) weights each segment by the detector's
Gaussian step at its edges, sigma from the line-width law at the edge; `.sharp` (opt-in, the earlier default) cuts the segments at
the edge channel. No Python counterpart: exSpy's background is a polynomial with no edge, so no parity row moves. The synthetic
generators blur their continuum with the detector resolution (`tools/edx-sim/detector_blur.py`). `validation: "none"`; tests
`ContinuumEdgeBroadeningTests` on a generated Al film whose edge is convolved with the detector (no measured spectrum committed).

Detector Si internal fluorescence: eXSpy 0.3.2 has no term for it (`EDSModel.add_family_lines` fits one Gaussian per X-ray line; no dead layer
and no detector efficiency either, the k-factor carries the efficiency), so the Si internal-fluorescence counts at Si Kα land in its `Si_Ka`
area. SpectroKit's fit does the same; its `.countsAboveEdge` reference shape, which would remove them, is opt-in. The simulator
absorption-truth test (`SpectroscopyAbsorptionTruthTests`) therefore holds the fitted Si Kα against the whole planted peak, sample line plus
internal fluorescence (2116 counts in the recipe-A pool, 236 of them internal fluorescence), and pins the measured bias: the fit with the empirical Al-edge continuum (the default before SpectroKit#156) reads
it 20.3 % low in counts (Si share 0.546 at% against 0.675 at%, 19 % low; the share gap is smaller because the fitted share keeps the
+1.5 % that the simulator's split-off Al Kα tail gives every minor line, which the target cancels), not the 8.7 % the test reported against the sample line alone.
`validation: "none"`.

## Where the source claims more than the tests show

- `NumpySum.swift` header: I_0 and I_t "bit for bit" against exSpy, citing `ThicknessPinsTests`. Those tests hold I_0 and I_t to
  1e-12 relative, which the written tolerance allows; the header should say so. The summation order itself is bit-tested (`testPairwiseSumEqualsNumpysSum`).
- `MassAbsorption.swift` header: all 90 FFAST lists "equal exSpy `ffast_mac.py` value for value", measured 2026-10-05. No test
  compares the table with exSpy's; the tests pin about 10 coefficients and mixtures.
- `XRayLineData.swift` / `XRayLines.swift`: the 947-row table is "verbatim" (a source hash is recorded). The tests assert about
  12 lines and the row count, not every row.
- design note eels-slice-2, archived in the suite's private folder (amendment of 2026-10-14): background fit, window sums and n "bit-identical to HyperSpy's
  (0.0)". The tests bound these at 1e-12 and 1e-10 relative, which the written tolerance allows; only window indices, energies and the low-loss
  intensity are asserted equal. The measured zero is true of the run, not of the test.
- `ElementWindows` (public) picks the default line by a Velox-style family rule; `XRayLines.defaultLines`, which equals exSpy's
  choice, is package. The public window path therefore does not reproduce `add_lines()` for heavy elements (Hf at 200 kV on an 80 keV axis picks
  L, exSpy picks K).
- `FitRange.swift` / `QuantificationMethod`: "eXSpy parity" for the polynomial (the default from SpectroKit#156 to #60; since #156 it stops at
  20 keV by default, and `DefaultBackgroundTests` holds that fit to exSpy's `lstsq` fit on one planted Al-free spectrum to 1e-4). It is pinned on one synthetic
  closed loop (model to 1e-7 counts) and FePt (2e-4 of the pin, since HyperSpy's `lm` stops short), not on a general case.
- The cross-section route of `ZetaFactor` has hand-recorded exSpy values (`testZetaAndCrossSectionPins`) but no fixture-driven
  iteration-for-iteration set like Cliff-Lorimer and zeta.

## Known limits and decisions

Open work is in the [issues](https://github.com/EMSuite/SpectroKit/issues), including the ones closed as *not planned* and
parked for later (t/λ speed #7, EELS fine structure #10, Richardson-Lucy and weighted MLLS #11, EDS calibration operations
#12, standards #14). Speed against HyperSpy and exSpy is in `docs/benchmarks.md`; benchmark rows for the EDX fit and auto ID
on a Velox spectrum image, the EELS power-law fit, edge quantification and the large sizes are not written yet.

- **t/λ with a fixed threshold** is 2x slower than HyperSpy at 64 x 64 x 2048 (9.1 ms against 4.5 ms). Untested hypothesis:
  the per-pixel pairwise sums (bit-faithful to NumPy) and the zero-loss argmax run single-threaded; parallelising the pixel
  loop is the cheap experiment. The estimated-threshold route is already 5x faster.
- **EDX Si K alpha** is counted against the whole planted Si K alpha peak (the sample line plus the detector's Si
  internal-fluorescence peak at the same energy), because that is what exSpy measures; against the sample line alone the bias
  is 10 %. The opt-in `.countsAboveEdge` reference shape takes the internal fluorescence out; it is not measured per detector.
- **EELS:** `power_law_extrapolation` on an unbinned axis is not offered (exSpy's Simpson branch is a factor two off the exact
  power law). Richardson-Lucy runs direct convolutions (1.1 s for 32 x 32 x 2048 at 15 iterations). Line profiles use hard
  cell membership, not partial pixel coverage; a corner's inner side has a gap of at most a pixel.
- **Sum and escape model:** one pile-up coefficient for the whole spectrum, the parents are the alpha lines of the strongest
  groups (family lines such as K beta are not parents), one common escape fraction. `PooledQuantification.plotModel`
  includes the peaks; the proposer and the unlisted-line check keep their own pile-up columns.
- **k-factor import:** the table is taken in exSpy's convention (C_A/C_B = k_A/k_B I_A/I_B); a vendor table in the inverse
  convention is the caller's to invert. A real Velox export has not been read.
- **Continuum Si dead-layer term** (`FitPolicy.continuumDeadLayer`, opt-in): a typed thickness reduces the shift a dead layer
  causes on a planted pool (`ContinuumDeadLayerTests`), but a fitted thickness is not identifiable on the empirical continuum
  (0.21 µm on a pool with none, Si moved by -2.3 sigma), because the step also takes up the sample's Al-absorption recovery
  above 1.56 keV. Type the thickness measured once on a Si-free standard.
- **The polynomial background (SpectroKit#156, the default until #60):** eXSpy's sixth-order polynomial, with no
  absorption edge, as `EDSModel.create_model` builds it, over the default range 0.2 to 20 keV (not exSpy's whole axis: on the 80 keV
  realistic-L synthetic, no Al, exSpy's line shapes with that polynomial and non-negative areas read the noise-free planted Ti, 3000
  counts, as 0 over the whole axis and 3594.5 over 0.2-20 keV; `SpectroscopyFitRangeTests.testP1b...` holds the kit's seeds there; a method recorded before, version 1, with the polynomial and no typed range
  still fits the whole axis, so it replays as it ran); the empirical continuum split at the Al K edge (1.5596 keV) is chosen with
  `.empiricalWithAlEdge` for a specimen with Al. Before, that split was the default for every specimen. Measured on exSpy's FePt
  example (`EDS_TEM_FePt_nanoparticles`, no Al; exSpy 0.3.2, a Python re-implementation of the kit's continuum, not the kit, fitted
  0.2 to 20 keV with exSpy's own line shapes): the Al-edge step lowered the residual sum of squares from 1.263e8 to 1.085e8 and moved
  Fe K-alpha from 1838 to 1970 counts (+7.2 %) and Pt L-alpha from 13430 to 13819 (+2.9 %) against the same continuum with no edge,
  a free parameter with no physical cause there. The proposer's fit (`FitSettings.standard`) still uses the empirical
  continuum, on a measurement ("The proposer's background").
- **Axis refinement:** offset and gain trade off on lines that span little of the axis
  (`AxisGateTests.testE3RefinementRecoversPlantedOffsetAndGain`).
