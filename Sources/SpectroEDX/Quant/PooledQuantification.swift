//
//  PooledQuantification.swift
//  Role: The Quantify verb's computation: one pooled spectrum + a `QuantificationMethod`
//        -> the fit (EDSFit), the energy axis refinement, net areas with sigma, the k-free ratios, and, ONLY
//        when a k source exists, at%/wt% with sigma as named terms. Nothing here draws or reads a view; the
//        room's controller calls it off the main actor and puts the answer in the model.
//
//  What is refused, with the reason in the result (never a silent default):
//    * no beam energy in the file and none typed: the continuum needs it -> `QuantificationRefusal`;
//    * at%: fewer than two quantified elements, no K line for one of them (the computed k covers K lines
//      only), an incomplete typed k, or Cliff-Lorimer's own refusal (`needTwoLines`) -> `abundanceRefusal`;
//    * absorption (on by default): GMS files (the tilt and the four segments are not read yet, open-items),
//      a missing tilt or segment value, or no typed thickness -> `absorption == .refused(reason)`. The at%
//      is then computed WITHOUT the correction and the result says so; it never pretends.
//
//  DEVIATIONS (named):
//    * Sum peaks (`FitPolicy.sumPeaks`, default `.whenSignificant`): exSpy fits one Gaussian per line and no sum peaks. The fit
//      tests the strongest line's self pair and, when its pile-up coefficient is 3 sigma above 0, keeps the sum peaks of the four
//      strongest lines (`EDSSumEscapeFit`, unvalidated); otherwise it is the exSpy-equivalent fit bit for bit. `.off` always is.
//      The axis refinement runs without them. The footer names the decision with its number.
//    * Absorption is iterated to 1e-7 % (eXSpy stops at 0.5 %): the sigma terms are finite differences of
//      the composition, and a loop that stops at 0.5 % would put steps into them.
//    * The absorption "model spread" is |at%(geometric-mean transmission) - at%(weighted-mean transmission)|. The
//      weighted mean is the method and the geometric mean only a comparison, so the spread is
//      a proxy for how much the averaging rule matters, NOT an uncertainty: it is printed beside the sigma as
//      "absorption model spread (AM vs GM)" and is kept OUT of `SigmaTerms.combined` and of the shown sigma. The real
//      absorption uncertainty would be a mass-absorption-coefficient term with a sourced sigma_mu; that is not here.
//    * Counting term: the fit covariance of the quantified areas propagated through Cliff-Lorimer (+
//      absorption) by central differences. The k term: each non-reference k moved by +-sigma_k (20 % flat,
//      the reference carries 0), the effects added in quadrature. The thickness term: central difference
//      of the whole correction over thickness +- sigma (`ThicknessPropagation`).
//    * Live-time normalisation is a REGION-COMPARISON control and is not applied here: every pixel's
//      lines share that pixel's live time and a pool is the counts-weighted mean of its pixels, so it does not change
//      the at% of a single pool.
//    * The k term moves each non-reference k independently by sigma_k; it ignores the correlation a computed set has
//      through its shared reference element (the factors are ratios to one k).
//
//  WHAT IS NOT ESTABLISHED (read before trusting a number):
//    * The axis refinement was REFUTED at low counts: on demo-edx-tiny (706 counts, 24 px) it found -3.0 eV / +0.58 %
//      gain against the planted +10 eV / -0.2 %. The sigma terms carry NO axis term, so a wrong refined axis is not in
//      the shown sigma. Its recovery against counts is unmeasured (open-items). A spectrum with one strong line does not
//      determine offset, gain and width together (issue 83); the refinement then ends against a bound
//      (`AxisRefinementSettings`), is reported not converged, and the file's axis is used, named in the warnings and footer.
//    * The absorption test (`SpectroscopyQuantifyTests`) checks plumbing only (applied/refused, terms present, the
//      composition moves); it does not check the correction against a truth geometry (open-items).
//

import Foundation
import SpectroCore

/// Why the whole Quantify run produced no fit. Carries the sentence shown to the user.
package nonisolated struct QuantificationRefusal: LocalizedError, Equatable {
    package let reason: String
    package init(_ reason: String) { self.reason = reason }
    package var errorDescription: String? { reason }
}

/// The data files the computed k and the absorption correction read (EPQ / FFAST / Krause; Resources/Spectroscopy).
public nonisolated struct QuantificationTables: Sendable {
    package let mac: MassAbsorptionTable
    package let cross: BoteSalvatCrossSection
    package let krause: KrauseFluorescenceYield
    package let weights: EPQLineWeights

    package init(directory: URL) throws {
        mac = try MassAbsorptionTable(contentsOf: directory.appendingPathComponent("FFastMAC.csv"))
        cross = try BoteSalvatCrossSection(directory: directory)
        krause = try KrauseFluorescenceYield(contentsOf: directory.appendingPathComponent("Krause1979.csv"))
        weights = try EPQLineWeights(contentsOf: directory.appendingPathComponent("LineWeights.csv"))
    }

    /// The files shipped in the app bundle (Resources/Spectroscopy), nil when any is missing.
    public static func bundled(in bundle: Bundle? = nil) -> QuantificationTables? {
        let bundle = bundle ?? .module   // SpectroKit's own copy (Resources/Spectroscopy); an app may pass its own bundle
        guard let url = bundle.url(forResource: "LineWeights", withExtension: "csv", subdirectory: "Spectroscopy")
            ?? bundle.url(forResource: "LineWeights", withExtension: "csv") else { return nil }
        return try? QuantificationTables(directory: url.deletingLastPathComponent())
    }
}

public nonisolated struct PooledQuantificationInput: Sendable {
    public var counts: [UInt64]
    public var axis: EnergyAxis
    public var method: QuantificationMethod
    public var metadata: SpectrumImageMetadata
    public var regionName: String
    public var pixelCount: Int
    public var resolutionMnKaEV: Double
    /// A refinement already computed for the same spectrum, elements and background (the controller caches it:
    /// it is the slow step and does not depend on the estimator, k or absorption).
    public var refinement: AxisRefinementResult?
    /// The choices the library made about the fit and the step to composition (`QuantificationPolicy.default` is what it has always
    /// done). A non-default policy is named in the result's footer. It is not part of `method`, whose hash it leaves alone.
    public var policy: QuantificationPolicy
    /// The sum-peak and common-escape-fraction components of the fit, chosen by the caller (0.10.0). nil, the default, leaves the
    /// choice to `policy.fit.sumPeaks` (sum peaks kept when the data support them); a model runs as given, and `SumEscapeModel()`
    /// (both off) is the default fit as it ran before sum peaks were the default. Unvalidated (no Python reference); named in the footer.
    public var sumEscape: SumEscapeModel? = nil

    public init(counts: [UInt64], axis: EnergyAxis, method: QuantificationMethod, metadata: SpectrumImageMetadata,
                 regionName: String, pixelCount: Int, resolutionMnKaEV: Double = 130,
                 refinement: AxisRefinementResult? = nil, policy: QuantificationPolicy = .default, sumEscape: SumEscapeModel? = nil) {
        self.sumEscape = sumEscape
        self.counts = counts; self.axis = axis; self.method = method; self.metadata = metadata
        self.regionName = regionName; self.pixelCount = pixelCount
        self.resolutionMnKaEV = resolutionMnKaEV; self.refinement = refinement; self.policy = policy
    }
}

public nonisolated struct PooledQuantification: Sendable {
    public enum AbsorptionStatus: Sendable, Equatable {
        case off
        /// Applied: the segment summary for the footer ("4 segments, take-off 21.6-68.3 deg") and the thickness.
        case applied(String)
        case refused(String)
    }

    /// The density the absorption correction took, and where it came from.
    public struct AbsorptionDensity: Sendable, Equatable {
        public enum Source: String, Sendable {
            /// Typed for the specimen (`QuantificationMethod.densityGPerCm3`).
            case typed
            /// exSpy's rule: the weight mean of the pure elements' densities at the final composition.
            case meanOfElements
        }
        public var gPerCm3: Double
        public var source: Source
        /// The elements that enter the mean with the density of their gas and hold more than `PooledQuantifier.gasShareWarningPercent` of the weight:
        /// why the mean is wrong for this specimen. Empty for a typed density and where the mean can stand.
        public var gases: [String] = []
        /// Whether the result asks for the specimen's density (its warning says so too).
        public var isDoubtful: Bool { !gases.isEmpty }
    }

    public struct Row: Sendable, Equatable {
        public var element: String
        public var groupID: String
        /// Fitted area of the group's alpha line, counts (>= 0).
        public var net: Double
        /// 1 sigma of `net`: counting statistics times `misfitFactor`.
        public var sigma: Double
        /// How much the counting sigma was enlarged because the fit does not describe the spectrum (`PooledQuantifier.misfitFactor`); 1 for a good fit.
        public var misfitFactor: Double = 1
        package var supported: Bool
        /// The non-negativity bound holds the area at 0: the number is an upper-limit region, not a measurement.
        public var atBound: Bool
        public var isReference: Bool
        /// Net / reference net; the reference row is 1 with no sigma.
        public var kFreeRatio: Double?
        public var kFreeSigma: Double?
        public var atomicPercent: Double?
        public var atomicSigma: Double?
        public var weightPercent: Double?
        public var weightSigma: Double?
        package var atomicTerms: SigmaTerms?
        package var weightTerms: SigmaTerms?
        /// "counting 0.6 % + k 20 % + ... = 21 % -> +-1.1 at%"
        /// Relative |GM - AM| of this row's at% / wt% (model spread, NOT an uncertainty and not in the terms or the sigma); nil when absorption was not applied.
        package var absorptionSpreadAtomic: Double?
        package var absorptionSpreadWeight: Double?
        public var atomicTermsText: String
        public var weightTermsText: String
        public var failure: String?
        /// WP3c: set when the row is NOT on the element's K-alpha group because K-alpha lies outside the fitted range (its
        /// column has no support there): names the group the row is on and why. nil on a K-alpha row.
        public var lineNote: String? = nil
    }

    public var method: QuantificationMethod
    public var rows: [Row]
    package var referenceElement: String?
    public var fit: EDSFitResult
    package var fileAxis: EnergyAxis
    public var usedAxis: EnergyAxis
    public var axisLocked: Bool
    public var refinement: AxisRefinementResult?
    /// Full-length (axis) curves for the plot; zero outside `fit.channels`.
    public var plotModel: [Double]
    public var plotBackground: [Double]
    package var kSet: KFactorSet?
    /// nil when at% was computed; the reason otherwise.
    public var abundanceRefusal: String?
    public var absorption: AbsorptionStatus
    /// The density in the absorption correction; nil where none was applied, or where it needs a composition (the elements' mean) and none came out.
    /// A typed density is given also without a composition.
    public var absorptionDensity: AbsorptionDensity? = nil
    public var warnings: [String]
    /// "chi2_red 1.04 (Pearson)" or "reduced deviance 1.02".
    package var qualityLabel: String
    package var quality: Double
    /// One line per setting that shaped the number (the results footer).
    public var footerLines: [String]
    /// The settings the reported fit ran with (axis, width, range, continuum, estimator): the unlisted-line check proposes on them.
    package var fitSettings: FitSettings
    /// The sum and escape peaks the reported fit modelled (`SumEscapeResult.componentCounts` on the full axis, 0 outside the fitted
    /// channels); nil when the sum/escape model is off. The unlisted-line check hands it to the proposer as explained counts.
    package var sumEscapeCounts: [Double]? = nil
    /// The fitted range as run and where its upper end came from (WP3c; the footer's "fit range" line).
    package var fitRange: FitRangeChoice
    /// WP3c: what one extra fit to the axis end does to each quantified net, when the axis runs past the default range;
    /// filled with the unlisted-line check (`FitRangeSensitivityCheck.attaching`), nil until then or when it does not apply.
    package var rangeSensitivity: FitRangeSensitivity? = nil
    /// The unlisted-line check (WP3b F1), filled by `UnlistedLineChecker.withholding` once it has run; nil until then.
    public var unlistedCheck: UnlistedLineCheck? = nil
    /// The check is running and at%, wt% and the k-free ratios are held (`UnlistedLineChecker.holding`).
    package var unlistedCheckPending = false
    /// A2: a caveat on the at% rows ("assumes the listed elements only; unlisted: Cu (net 139 411) ..."), set by the unlisted-line
    /// check; "unlisted-line check running" while it runs; nil when the check found nothing. Never blanks a number.
    public var abundanceCaveat: String? = nil
    /// The sum-peak (and escape) model the reported fit ran with; nil for the fit without sum peaks (one Gaussian per line).
    /// Set by the caller's `PooledQuantificationInput.sumEscape`, or by `FitPolicy.sumPeaks` when the caller passes none.
    public var appliedSumEscape: SumEscapeModel? = nil
    /// The detector Si dead layer of the continuum as run (typed or fitted), micrometres; nil when the term is off
    /// (`FitPolicy.continuumDeadLayer`). validation: "none".
    public var continuumDeadLayerMicrons: Double? = nil

    public var hasAbundance: Bool { abundanceRefusal == nil }
    /// "\u{03C7}\u{00B2}\u{1D63} 54.8 (Pearson)" or "reduced deviance 1.02": shown beside the at% always (R7).
    public var qualityText: String { PooledQuantifier.qualityText(label: qualityLabel, value: quality) }
    /// "unvalidated" whenever an at% was produced: the cross-section source is validation "none".
    public static let abundanceValidation = "none"
}

public nonisolated enum PooledQuantifier {

    // MARK: Entry

    /// Cancellable: `cancelled` is asked at the step boundaries (before the axis refinement, inside it
    /// once per simplex iteration, before the fit and before the rows); `SpectroCancelled` propagates, never swallowed into a
    /// warning or a refusal, and nothing partial is returned. `progress` is monotone in 0...1 and ends at 1.
    public static func run(_ input: PooledQuantificationInput, tables: QuantificationTables?,
                            cancelled: @Sendable () -> Bool = SpectroCancellation.task,
                            progress: (@Sendable (Double) -> Void)? = nil) throws -> PooledQuantification {
        try SpectroCancellation.check(cancelled)
        progress?(0)
        var method = input.method
        let policy = input.policy
        if let why = policy.problem { throw QuantificationRefusal(why) }
        let active = method.elements.filter { $0.role != .off }.map(\.symbol)
        guard !active.isEmpty else { throw QuantificationRefusal("No element is switched on: pick elements in Elements & maps.") }
        guard let beam = method.beamEnergyKeV ?? input.metadata.beamEnergyKeV, beam > 0 else {
            throw QuantificationRefusal("The file does not state the beam energy and none is typed: the continuum model needs it. Type it in the Quantify inspector.")
        }
        let counts = input.counts.map { Double($0) }
        guard counts.count == input.axis.size else { throw QuantificationRefusal("The spectrum and the energy axis differ in length.") }
        guard counts.contains(where: { $0 > 0 }) else { throw QuantificationRefusal("This region holds no counts.") }

        // WP3c: the fitted range's upper end, typed (Expert) or the default, on the axis the fit runs on.
        if let t = method.fitToKeV, !(t.isFinite && t > policy.fit.fitFromKeV) {
            throw QuantificationRefusal("The typed fit range end (\(t) keV) must be above the \(policy.fit.fitFromKeV) keV start.")
        }
        func range(_ axis: EnergyAxis) -> FitRangeChoice {
            FitRangeChoice(method: method, fileAxis: input.axis, usedAxis: axis, beamEnergy: beam, policy: policy.fit)
        }
        // The continuum's detector efficiency, when the policy asks for one (the library's FFAST table when none was supplied).
        var continuumEfficiency: (any DetectorEfficiency)?
        if let layers = policy.fit.continuumEfficiency {
            guard let table = tables?.mac ?? MassAbsorptionTable.bundled else {
                throw QuantificationRefusal("The continuum's detector efficiency needs the mass-absorption table, which is not available in this build.")
            }
            continuumEfficiency = SDDEfficiency(table: table, layers: layers)
        }
        // The detector Si dead-layer term: a typed thickness enters every fit (refinement included); a fitted one is fitted on
        // the axis the final fit uses, below, and the refinement runs without it.
        let baseEfficiency = continuumEfficiency
        var deadLayerTable: MassAbsorptionTable?
        if let d = policy.fit.continuumDeadLayer, method.background == .empiricalWithAlEdge {
            guard let table = tables?.mac ?? MassAbsorptionTable.bundled else {
                throw QuantificationRefusal("The continuum's Si dead layer needs the mass-absorption table, which is not available in this build.")
            }
            deadLayerTable = table
            if let t = d.microns { continuumEfficiency = DeadLayerFit.efficiency(base: baseEfficiency, microns: t, table: table) }
        }

        func settings(axis: EnergyAxis) -> FitSettings {
            var s: FitSettings
            switch method.background {
            case .empiricalWithAlEdge:
                s = FitSettings.standard(elements: active, axis: axis, resolutionMnKaEV: input.resolutionMnKaEV, beamEnergy: beam,
                                         efficiency: continuumEfficiency, policy: policy.fit)
            case .wholeRangePolynomial6:
                let order = min(max(method.polynomialOrder ?? 6, 0), policy.fit.maximumPolynomialOrder)
                s = FitSettings(elements: active, resolutionMnKaEV: input.resolutionMnKaEV, beamEnergy: beam,
                                fitFrom: policy.fit.fitFromKeV, fitTo: range(axis).toKeV, background: .polynomial(order: order),
                                escapePeaks: policy.fit.escapePeaks)
            case .flexible:
                s = FitSettings(elements: active, resolutionMnKaEV: input.resolutionMnKaEV, beamEnergy: beam,
                                fitFrom: policy.fit.fitFromKeV, fitTo: range(axis).toKeV,
                                background: .flexible(FlexibleContinuum(beamEnergy: beam)), escapePeaks: policy.fit.escapePeaks)
            }
            s.method = method.estimator == .leastSquares ? .leastSquares : .poissonML(policy.fit.irls)
            s.fitTo = range(axis).toKeV
            s.lineTail = policy.fit.lineTail
            s.lineWeights = policy.fit.lineWeights
            return s
        }

        var warnings: [String] = []
        // Axis: refine on the pooled spectrum unless locked; keep the file's values beside the refined ones.
        let locked = method.lockEnergyAxis == true
        var refinement: AxisRefinementResult?
        var axis = input.axis
        var resolution = input.resolutionMnKaEV
        if !locked {
            refinement = input.refinement
            if refinement == nil {
                do { refinement = try EnergyAxisRefinement.refine(counts: counts, fileAxis: input.axis,
                                                                  fileResolutionMnKaEV: input.resolutionMnKaEV, settings: settings(axis: input.axis),
                                                                  options: policy.fit.axisRefinement, cancelled: cancelled, progress: progress.map { p in { @Sendable f in p(f * 0.8) } })
                }
                catch let c as SpectroCancelled { throw c }
                catch { warnings.append("axis refinement failed (\(error)); the file's axis is used") }
            }
            if let r = refinement {
                // A refinement that ended against a bound is not a minimum (issue 83: a one-line spectrum walked to gain +444 %).
                if !r.parametersAtBound.isEmpty {
                    warnings.append("axis refinement stopped at its bound (\(r.boundText)): the spectrum does not determine the energy axis; the file's axis is used")
                } else if r.rssRefined < r.rssFile {
                    axis = r.refinedAxis; resolution = r.resolutionMnKaEV
                    if !r.converged { warnings.append("axis refinement reached its iteration cap (\(r.iterations)) without converging; the refined axis is used") }
                }
                else { warnings.append("axis refinement did not lower the residual; the file's axis is used") }
            }
        }
        var fitSettings = settings(axis: axis)
        fitSettings.resolutionMnKaEV = resolution
        let fitRange = range(axis)
        var deadLayerMicrons: Double?
        // The fitted dead layer's warning, finished after the sum-peak decision (whether the final fit includes the sum/escape
        // model is known only then), and its place in `warnings`.
        var deadLayerNote: (text: String, at: Int)?
        if policy.fit.continuumDeadLayer != nil, deadLayerTable == nil {
            let used = method.background == .flexible ? "smooth" : "polynomial"
            warnings.append("the Si dead-layer term applies to the continuum background only; not used with the \(used) background")
        }
        if let d = policy.fit.continuumDeadLayer, let table = deadLayerTable {
            if let t = d.microns { deadLayerMicrons = t }
            else {
                let r: DeadLayerFit.Result
                do {
                    r = try DeadLayerFit.fit(counts: counts, axis: axis, settings: fitSettings, base: baseEfficiency, table: table,
                                             maximumMicrons: d.maximumMicrons, cancelled: cancelled)
                }
                catch let c as SpectroCancelled { throw c }
                catch {
                    let why = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                    throw QuantificationRefusal("The fit could not run: \(why).")
                }
                deadLayerMicrons = r.microns
                fitSettings = DeadLayerFit.settings(fitSettings, base: baseEfficiency, microns: r.microns, table: table)
                deadLayerNote = (String(format: "Si dead layer fitted: %.4f \u{00B5}m; the area sigmas are conditional on it", r.microns),
                                 warnings.count)
                if r.atUpperBound {
                    warnings.append(String(format: "the fitted Si dead layer sits at its upper bound (%.3g \u{00B5}m): the bound, not the data, set it", d.maximumMicrons))
                }
            }
        }
        let fit: EDSFitResult
        try SpectroCancellation.check(cancelled)
        progress?(0.85)
        var sumEscapeLines: [String] = []
        var applied: SumEscapeModel?
        var keptSumEscape: SumEscapeResult?
        do {
            if let model = input.sumEscape {
                // The caller chose the model: it runs as asked (an `isOff` model is the default fit).
                if !model.isOff {
                    let r = try EDSSumEscapeFit.run(counts: counts, axis: axis, settings: fitSettings, model: model,
                                                    escapeRatioWarning: policy.fit.escapeRatioWarning, cancelled: cancelled)
                    fit = r.fit; sumEscapeLines = r.parameters; applied = model; keptSumEscape = r
                } else {
                    fit = try EDSFit.run(counts: counts, axis: axis, settings: fitSettings, escapeRatioWarning: policy.fit.escapeRatioWarning)
                }
            } else {
                switch policy.fit.sumPeaks {
                case .off:
                    fit = try EDSFit.run(counts: counts, axis: axis, settings: fitSettings, escapeRatioWarning: policy.fit.escapeRatioWarning)
                case .always:
                    let model = SumEscapeModel(sumPeaks: true)
                    let r = try EDSSumEscapeFit.run(counts: counts, axis: axis, settings: fitSettings, model: model,
                                                    escapeRatioWarning: policy.fit.escapeRatioWarning, cancelled: cancelled)
                    fit = r.fit; applied = model; sumEscapeLines = r.parameters; keptSumEscape = r
                case .whenSignificant:
                    // The test: the self pair of the strongest line alone (Al K-alpha + Al K-alpha in an Al alloy), the largest sum
                    // peak and the one least likely to sit on an unlisted line. The full model's cross pairs can absorb the misfit of an
                    // unlisted line at E_i + E_j (Ni K-alpha + O K-alpha on Cu K-alpha, measured on a synthetic spectrum with no pile-up),
                    // so they are not the test.
                    let probe = try EDSSumEscapeFit.run(counts: counts, axis: axis, settings: fitSettings,
                                                        model: SumEscapeModel(sumPeaks: true, parentCount: 1),
                                                        escapeRatioWarning: policy.fit.escapeRatioWarning, cancelled: cancelled)
                    let z = SumPeakRule.significance(probe, misfit: sumPeakMisfit(probe.fit, estimator: method.estimator))
                    let pair = probe.sumPeaks.first?.label ?? "no self pair in the fitted range"
                    var kept = false
                    if probe.converged && z >= policy.fit.sumPeakSignificance {
                        let model = SumEscapeModel(sumPeaks: true)
                        let r = try EDSSumEscapeFit.run(counts: counts, axis: axis, settings: fitSettings, model: model,
                                                        escapeRatioWarning: policy.fit.escapeRatioWarning, cancelled: cancelled)
                        if r.converged {
                            fit = r.fit; applied = model; kept = true; keptSumEscape = r
                            sumEscapeLines = [String(format: "sum peaks kept: %@ alone is c / \u{03C3}_c = %.1f \u{2265} %g above 0 (\u{03C3}_c scaled by \u{221A}max(misfit, 1))",
                                                     pair, z, policy.fit.sumPeakSignificance)] + r.parameters
                            // A real line under the self pair is read as pile-up and never named by the unlisted-line check: say which.
                            if let e = probe.sumPeaks.first?.energyKeV {
                                let near = SumPeakRule.coincidentLines(energy: e, resolutionMnKaEV: fitSettings.resolutionMnKaEV, listed: active)
                                if !near.isEmpty {
                                    let names = near.prefix(4).map { String(format: "%@ %.3f keV", $0.id, $0.energy) }.joined(separator: ", ")
                                    let caveat = String(format: "the %@ sum peak (%.3f keV) lies within one FWHM of %@: a real line there is read as pile-up; list the element to test it",
                                                        pair, e, names)
                                    sumEscapeLines.insert(caveat, at: 1)
                                    warnings.append(caveat)
                                }
                            }
                        } else {
                            fit = probe.baseline
                            sumEscapeLines = ["sum peaks tested, not kept: the full sum-peak model did not converge; the default fit (one Gaussian per line, no sum peaks)"]
                        }
                    } else {
                        fit = probe.baseline
                    }
                    if !kept && sumEscapeLines.isEmpty {
                        // Not supported by the data: the default fit (the baseline of the same settings, bit for bit).
                        sumEscapeLines = [String(format: "sum peaks tested, not kept: %@ alone is c / \u{03C3}_c = %@ (needs %g)%@; the default fit (one Gaussian per line, no sum peaks)",
                                                 pair, z.isFinite ? String(format: "%.1f", z) : "n/a", policy.fit.sumPeakSignificance,
                                                 probe.converged ? "" : ", the alternation did not converge")]
                    }
                }
            }
        }
        catch let cancel as SpectroCancelled { throw cancel }
        catch {
            let why = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            throw QuantificationRefusal("The fit could not run: \(why).")
        }
        if let note = deadLayerNote {
            // `applied` is the sum/escape model the final fit ran with, from the caller or from `policy.fit.sumPeaks`.
            warnings.insert(note.text + (applied != nil ? "; fitted without the sum/escape model, which the final fit includes" : "")
                            + (locked ? "" : "; the axis refinement ran without it"), at: note.at)
        }
        // The sum and escape peaks the kept model explains, on the full axis (0 outside the fitted channels).
        var sumEscapeCounts: [Double]?
        if let r = keptSumEscape {
            var full = [Double](repeating: 0, count: axis.size)
            for (k, ch) in r.fit.channels.enumerated() where k < r.componentCounts.count { full[ch] = r.componentCounts[k] }
            sumEscapeCounts = full
        }
        // The fit appends the weak-line bias note to every continuum fit; it is a statement about a weak line beside Al K-alpha
        // (measured at Mg K-alpha on synthetic data), so it is kept only when that situation is in this result.
        warnings += fit.warnings.filter { $0 != ContinuumForm.weakLineBiasNote }
        if fit.warnings.contains(ContinuumForm.weakLineBiasNote),
           weakLineBiasApplies(groupIDs: fit.groupIDs, values: fit.values, quantified: method.elements.filter { $0.role == .quantify }.map(\.symbol)) {
            warnings.append(ContinuumForm.weakLineBiasNote)
        }

        try SpectroCancellation.check(cancelled)
        progress?(0.95)
        // Plot curves: the model, and the background as the fitted continuum columns.
        let lineModel = EDSLineModel.build(elements: active, axis: axis, beamEnergy: beam, resolutionMnKaEV: resolution,
                                           escapePeaks: fitSettings.escapePeaks, lineTail: fitSettings.lineTail,
                                           lineWeights: fitSettings.lineWeights)
        let design = LinearDesign.build(model: lineModel, axis: axis, channels: fit.channels, background: fitSettings.background,
                                        shapes: fitSettings.referenceShapes, counts: counts)
        var plotModel = [Double](repeating: 0, count: axis.size), plotBackground = plotModel
        for (k, c) in fit.channels.enumerated() {
            plotModel[c] = fit.model[k]
            var b = 0.0
            for (col, coef) in zip(design.backgroundColumns, fit.backgroundCoefficients) { b += coef * col.values[k] }
            plotBackground[c] = b
        }

        let isML = method.estimator == .poissonMaximumLikelihood
        let rightFit = isML ? rightDeviance(fit) : 1
        // Rows: one per quantified element, on its K alpha group when the fitted range supports it (WP3c), else on its
        // highest-energy supported group, named in the row; with no supported group, on K alpha (or the first) to say so.
        let quantified = method.elements.filter { $0.role == .quantify }.map(\.symbol)
        var rows: [PooledQuantification.Row] = []
        var groupIndex: [Int?] = []
        for el in quantified {
            let ids = fit.groupIDs.indices.filter { fit.groupIDs[$0].hasPrefix(el + "_") }
            let ka = ids.first { fit.groupIDs[$0] == el + "_Ka" }
            let energy = { (i: Int) in XRayLines.line(fit.groupIDs[i])?.energy ?? 0 }
            let gi: Int?
            if let k = ka, fit.supported[k] { gi = k }
            else if let best = ids.filter({ fit.supported[$0] }).max(by: { energy($0) < energy($1) }) { gi = best }
            else { gi = ka ?? ids.first }
            groupIndex.append(gi)
            guard let g = gi else {
                rows.append(emptyRow(el, "no line of \(el) lies in the fitted range (\(fitRange.rangeText))"))
                continue
            }
            var row = emptyRow(el, nil)
            row.groupID = fit.groupIDs[g]
            if let k = ka, k != g {
                row.lineNote = String(format: "fitted on %@: %@ (%.2f keV) lies outside the fit range %@", fit.groupIDs[g], fit.groupIDs[k],
                                      energy(k), fitRange.rangeText)
            }
            row.supported = fit.supported[g]; row.atBound = fit.atBound[g]
            row.misfitFactor = misfitFactor(fit, group: g, quality: isML ? fit.reducedDeviance / rightFit : fit.pearsonReducedChiSquared, axis: axis,
                                            resolutionMnKaEV: fitSettings.resolutionMnKaEV)
            row.net = fit.values[g]; row.sigma = fit.sigma(at: g) * row.misfitFactor
            if !fit.supported[g] { row.failure = "\(fit.groupIDs[g]) has no support in the fitted range" }
            rows.append(row)
        }

        // The k-free ratio: area / reference area (shown above at%, and independent of k). Reference: kReference, else the
        // policy's element when it is quantified and measured, else the largest area. A method recorded before #161 has no rule: Al first.
        let valid = rows.indices.filter { rows[$0].failure == nil && rows[$0].net > 0 }
        var referenceIndex: Int?
        if let r = method.kReference, let i = rows.indices.first(where: { rows[$0].element == r && valid.contains($0) }) { referenceIndex = i }
        else if let fallback = policy.abundance.fallbackReference ?? (method.referenceRule == nil ? "Al" : nil),
                let al = rows.indices.first(where: { rows[$0].element == fallback && valid.contains($0) }) { referenceIndex = al }
        else { referenceIndex = valid.max { rows[$0].net < rows[$1].net } }
        if let ri = referenceIndex, let gr = groupIndex[ri] {
            for i in rows.indices where rows[i].failure == nil {
                if i == ri { rows[i].isReference = true; rows[i].kFreeRatio = 1; continue }
                guard let g = groupIndex[i] else { continue }
                let ratio = rows[i].net / rows[ri].net
                rows[i].kFreeRatio = ratio
                if rows[i].net > 0 {
                    // Each area's variance times its own misfit factor squared, their covariance times both factors, as the at% (`abundance`).
                    let rel = fit.ratioRelativeVariance(g, gr), fi = rows[i].misfitFactor, fr = rows[ri].misfitFactor
                    let vi = pow(fit.sigma(at: g) / rows[i].net, 2), vr = pow(fit.sigma(at: gr) / rows[ri].net, 2)
                    let scaled = fi == 1 && fr == 1 ? rel : fi * fi * vi + fr * fr * vr - fi * fr * (vi + vr - rel)
                    rows[i].kFreeSigma = scaled.isFinite && scaled >= 0 ? ratio * scaled.squareRoot() : rows[i].sigma / rows[ri].net
                } else {
                    rows[i].kFreeSigma = rows[i].sigma / rows[ri].net
                }
            }
        }

        // at%: only with a k source.
        var kSet: KFactorSet?
        var abundanceRefusal: String?
        let absorptionPlan = absorptionPlan(method, input.metadata, tables)
        let referenceName = referenceIndex.map { rows[$0].element }
        do {
            try abundance(rows: &rows, groupIndex: groupIndex, fit: fit, quantified: quantified, method: &method,
                          plan: absorptionPlan, tables: tables, beam: beam, referenceElement: referenceName, policy: policy.abundance,
                          kSetOut: &kSet, warnings: &warnings)
        } catch let e as QuantificationRefusal {
            abundanceRefusal = e.reason
        } catch {
            abundanceRefusal = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }

        let density = absorptionDensity(absorptionPlan, rows: rows)
        if let density, density.isDoubtful { warnings.append(densityWarning(density)) }

        var absorption = absorptionPlan.status
        if case .applied(let s) = absorption, let density { absorption = .applied(s + ", " + densityText(density)) }
        let quality = isML ? fit.reducedDeviance : fit.pearsonReducedChiSquared
        let qualityLabel = isML ? "reduced deviance" : "\u{03C7}\u{00B2}\u{1D63} (Pearson)"

        var footer = ["\(fit.methodLabel) \u{00B7} \(fit.backgroundLabel) \u{00B7} \(fit.escapeLabel)" + (fit.lineShapeLabel == LineTail.label(nil) ? "" : " \u{00B7} \(fit.lineShapeLabel)")]
        if locked { footer.append("energy axis: the file's (locked)") }
        else if let r = refinement {
            footer.append(String(format: "energy axis: file %.3f keV + %.4f keV/ch \u{2192} refined %+.1f eV, gain %+.3f %%, FWHM(Mn K\u{03B1}) %.0f eV%@",
                                 r.fileOffset, r.fileScale, r.offsetShiftEV, r.gainShift * 100, r.resolutionMnKaEV,
                                 !r.parametersAtBound.isEmpty ? "; NOT used (stopped at its bound: \(r.boundText))"
                                    : axis == r.refinedAxis ? "" : "; NOT used (residual not lower)"))
        }
        if let b = BeamEnergy.provenance(typedKeV: input.method.beamEnergyKeV, metadata: input.metadata) { footer.append(b) }
        footer.append("\(fitRange.footerText) \u{00B7} \(input.pixelCount) px pooled (\(input.regionName))")
        if let p = policy.footerLine { footer.append(p) }
        footer += sumEscapeLines
        // WP3b F3's wording item (D5: list x range x estimator moved Ti by ~ +-20 % against a counting sigma of ~4 %).
        footer.append(sigmaScopeLine)
        let enlarged = misfitLine(rows, label: qualityLabel)
        footer.append(sigmaFitLine(label: qualityLabel, value: quality, listed: enlarged != nil, rightFit: rightFit))   // the fit's own misfit, stated beside the scope (no bar, no colour)
        if let enlarged { footer.append(enlarged) }
        warnings += misfitWarnings(rows, label: qualityLabel, quality: quality, rightFit: rightFit)
            + weakNeighbourWarnings(rows: rows, fit: fit, policy: policy.fit, axis: axis, background: plotBackground,
                                    isSmooth: method.background == .flexible && method.estimator == .poissonMaximumLikelihood)
        if let k = kSet {
            footer.append("k: \(k.source) (\(k.date)); \(sigmaKDescription(k))")
            if let r = referenceName { footer.append("k-free ratio: net / net(\(r))") }
        } else if let why = abundanceRefusal {
            footer.append("at%: not computed \u{2014} \(why)")
        }
        switch absorption {
        case .off: footer.append("absorption correction: off")
        case .applied(let s): footer.append("absorption: \(s)")
        case .refused(let why): footer.append("absorption: not applied \u{2014} \(why)")
        }

        try SpectroCancellation.check(cancelled)
        progress?(1)
        var result = PooledQuantification(
            method: method, rows: rows, referenceElement: referenceIndex.map { rows[$0].element }, fit: fit,
            fileAxis: input.axis, usedAxis: axis, axisLocked: locked, refinement: refinement,
            plotModel: plotModel, plotBackground: plotBackground, kSet: kSet, abundanceRefusal: abundanceRefusal,
            absorption: absorption, warnings: warnings, qualityLabel: qualityLabel, quality: quality, footerLines: footer,
            fitSettings: fitSettings, fitRange: fitRange)
        result.absorptionDensity = density
        result.sumEscapeCounts = sumEscapeCounts
        result.appliedSumEscape = applied
        result.continuumDeadLayerMicrons = deadLayerMicrons
        return result
    }

    /// The model a refit of the same quantification must run with so that it repeats this result's sum-peak decision instead of
    /// taking it again on other data (the unlisted-line and fit-range checks): the applied model, or an off model (the default fit).
    package static func sameSumEscape(as q: PooledQuantification) -> SumEscapeModel {
        q.appliedSumEscape ?? SumEscapeModel()
    }

    /// `refit` (the reported fit's input with one thing changed) set to repeat `q`'s data-driven fit choices instead of taking them
    /// again on its own data: the sum-peak decision (`sameSumEscape(as:)`) and, when `q` fitted the Si dead layer, its thickness,
    /// typed. A typed thickness is left as it is. When `q` ran on an unlocked axis without a refinement result (the refinement
    /// failed and the file's axis was used), the refit is locked to the file's axis too, so it does not refine one of its own.
    package static func pinningReportedChoices(_ refit: PooledQuantificationInput, as q: PooledQuantification) -> PooledQuantificationInput {
        var out = refit
        out.sumEscape = sameSumEscape(as: q)
        if !q.axisLocked, q.refinement == nil { out.method.lockEnergyAxis = true }
        if let d = out.policy.fit.continuumDeadLayer, d.microns == nil, let t = q.continuumDeadLayerMicrons {
            out.policy.fit.continuumDeadLayer = .given(microns: t)
        }
        return out
    }

    /// What every shown sigma covers (WP3b F3 wording): the fit's counting statistics, not the choice of model.
    /// R7 (wp3e item 2): "\u{03C7}\u{00B2}\u{1D63} 54.8 (Pearson)" / "reduced deviance 1.02". Three significant figures at most; no
    /// threshold: the expectation of 1 is a property of the statistic, not a measured cliff.
    public static func qualityText(label: String, value: Double) -> String {
        let (name, suffix) = qualityParts(label)
        return "\(name) \(formattedQuality(value))\(suffix)"
    }

    /// "\u{03C3} is counting statistics alone where \u{03C7}\u{00B2}\u{1D63} is 1 or less; this fit is at 54.8 (Pearson)": when a sigma holds more, and what this fit is.
    /// `listed`: the next line of the footer lists enlarged errors. In a whole fit that needs none those are lines enlarged for the channels around them, so
    /// the sentence leaves them out. `rightFit`: what a right fit has instead of 1 (`rightDeviance`). The numbers are compared as they are shown.
    package static func sigmaFitLine(label: String, value: Double, listed: Bool = false, rightFit: Double = 1) -> String {
        let (name, suffix) = qualityParts(label), shown = formattedQuality(value), limit = formattedQuality(rightFit)
        let counts = limit == "1.00" ? "1 or less" : "\(limit) or less, what a right fit has with so few counts in many channels"
        let within = (Double(shown) ?? .infinity) <= (Double(limit) ?? 1)
        return "\u{03C3} is counting statistics alone where \(name) is \(counts)\(listed && within ? " and the line is not listed below" : ""); this fit is at \(shown)\(suffix)"
    }

    private static func qualityParts(_ label: String) -> (name: String, suffix: String) {
        label.hasSuffix(" (Pearson)") ? (String(label.dropLast(" (Pearson)".count)), " (Pearson)") : (label, "")
    }

    private static func formattedQuality(_ x: Double) -> String {
        guard x.isFinite else { return "n/a" }
        return String(format: abs(x) >= 100 ? "%.0f" : (abs(x) >= 10 ? "%.1f" : "%.2f"), x)
    }

    package static let sigmaScopeLine = "\u{03C3}: counting and misfit; model choice can move a weak line by more"

    // MARK: Errors that grow with a bad fit

    /// The reduced deviance a right maximum-likelihood fit of these counts has, never below 1: the mean over the channels of what each adds
    /// (`PoissonMLFit.expectedDeviance`). A channel with one or two counts adds 1.15, and a whole weak spectrum can
    /// come to 1.1: a good fit is not to be called bad for that.
    package static func rightDeviance(_ fit: EDSFitResult) -> Double {
        guard !fit.model.isEmpty else { return 1 }
        let mean = fit.model.reduce(0) { $0 + PoissonMLFit.expectedDeviance($1) } / Double(fit.model.count)
        return mean.isFinite ? max(mean, 1) : 1
    }

    /// How badly a fit misses the counts, for `SumPeakRule.significance`: the reduced chi-squared, or for the maximum-likelihood fit the reduced deviance over
    /// that of a right fit, so that few counts alone do not hide a sum peak.
    package static func sumPeakMisfit(_ fit: EDSFitResult, estimator: QuantificationMethod.Estimator) -> Double {
        estimator == .poissonMaximumLikelihood ? fit.reducedDeviance / rightDeviance(fit) : fit.pearsonReducedChiSquared
    }

    /// What a line's counting sigma is multiplied by: the square root of `quality` where that is above 1. `quality` is the reduced chi-squared, and for the
    /// maximum-likelihood fit the reduced deviance over that of a right fit (`rightDeviance`). HyperSpy does this for every parameter of a least-squares fit (`BaseModel._calculate_parameter_std`,
    /// `_calculate_covariance`: variance = covariance x RSS / (n - p)), not for its Poisson maximum-likelihood fit, where the deviance is this kit's
    /// choice. Two departures: a chi-squared below 1 does not shrink the sigma, as the
    /// Poisson variance of the counts is known here; and the channels around the line (1.5 FWHM either side) are also looked at by themselves,
    /// because a line the model lacks is lost in the average over some thousand channels. Their value counts only where chance does not explain it
    /// (`ChiSquaredChance`: a right model passes the limit once in 1000 lines).
    package static func misfitFactor(_ fit: EDSFitResult, group g: Int, quality: Double, axis: EnergyAxis, resolutionMnKaEV: Double) -> Double {
        var worst = quality.isFinite ? max(quality, 1) : 1
        if let e = XRayLines.line(fit.groupIDs[g])?.energy, let fwhm = XRayLines.fwhm(resolutionMnKaEV: resolutionMnKaEV, atEnergy: e) {
            var sum = 0.0, variance = 0.0, n = 0.0
            for (k, c) in fit.channels.enumerated() where abs(axis.offset + axis.scale * Double(c) - e) <= 1.5 * fwhm {
                sum += fit.standardizedResidual[k] * fit.standardizedResidual[k]; n += 1
                variance += 2 + 1 / max(fit.model[k], 1e-3)
            }
            if n >= 3, sum / n > ChiSquaredChance.limit(degreesOfFreedom: n, variance: variance) { worst = max(worst, sum / n) }
        }
        return worst.squareRoot()
    }

    /// The factors in the footer, where one is worth reading.
    package static func misfitLine(_ rows: [PooledQuantification.Row], label: String) -> String? {
        let grown = rows.filter { $0.failure == nil && $0.misfitFactor >= 1.05 }
        guard !grown.isEmpty else { return nil }
        let factors = grown.map { "\($0.element) \u{00D7}\(misfitFactorText($0.misfitFactor))" }.joined(separator: ", ")
        return "\u{03C3} enlarged where the fit is bad: \(factors) "
            + "(\(label.hasSuffix(" (Pearson)") ? "\u{221A}\u{03C7}\u{00B2}\u{1D63} of the whole fit, as HyperSpy does" : "the root of (the whole fit's reduced deviance / a right fit's)"), "
            + "or \u{221A}\u{03C7}\u{00B2}\u{1D63} of the channels around the line where that is larger)"
    }

    /// From a factor of 1.2 on the result says that the enlarged sigma may not be enough: HyperSpy's rule takes the misfit as random from channel to
    /// channel, and a line the model lacks is not. On a simulated AlMgSi pool 1000 unlisted counts at 1.10 keV move Si by 5 of its enlarged sigmas at a
    /// factor of 1.4 (polynomial background, least squares). The default fit, with the energy axis locked, keeps Si and puts Mg at 0 +- 39, where 96 are planted. `rightFit` as in `sigmaFitLine`.
    package static func misfitWarnings(_ rows: [PooledQuantification.Row], label: String, quality: Double, rightFit: Double = 1) -> [String] {
        let bad = rows.filter { $0.failure == nil && $0.misfitFactor >= 1.2 }
        guard !bad.isEmpty else { return [] }
        let errors = bad.map { "\($0.element) \(misfitFactorText($0.misfitFactor)) times" }.joined(separator: ", ")
        // Around the line itself, where its channels are worse than the whole fit. That the whole does not show it is said only of a whole that is right as
        // the footer says it: a good number for the whole beside a large error would puzzle.
        let isLocal = bad.allSatisfy { $0.misfitFactor > 1.001 * max(quality / rightFit, 1).squareRoot() }
        let isWholeRight = (Double(formattedQuality(quality)) ?? .infinity) <= (Double(formattedQuality(rightFit)) ?? 1)
        let place = isLocal ? " around \(bad.count == 1 ? "this line" : "these lines")" : ""
        let whole = isLocal && isWholeRight ? ", which the whole fit's \(qualityText(label: label, value: quality)) does not show" : ""
        return ["the \u{03C3} is larger than counting alone gives (\(errors)) because the fit misses the spectrum\(place) by more than its noise\(whole). "
            + "The value can be off by more: look for a missing element"]
    }

    private static func misfitFactorText(_ x: Double) -> String { String(format: x >= 10 ? "%.0f" : "%.1f", x) }

    /// How well the smooth background is known under a weak line beside a strong one, as a share of itself: on 18 measured films it differed from a line
    /// drawn through the channels either side of Mg K-alpha by 5.6 % (rms), exSpy's polynomial by 48 % (docs/parity.md, "The background under the lines").
    package static let smoothBackgroundError = 0.06

    /// A weak quantified line on the low-energy side of a line at least 50 times stronger and within 4 FWHM of it: the background and the strong line's tail
    /// decide its area, not the counts. On the simulated AlMgSi pools (Mg 0.6 at%, Al K-alpha 300 times stronger; noise-free, axis locked) Mg K-alpha reads +70 to +77 %
    /// with the polynomial background and -13 to -43 % with the continuum split at the Al K edge (SpectroKit#60): these always warn. The smooth background
    /// fitted by maximum likelihood reads -6 to +2 % there (-14 % on the pool that holds Ga, when Ga is
    /// not listed), and warns only where its own error (`smoothBackgroundError`) is more than the line's sigma: with many counts.
    /// Fitted by least squares it reads 26 to 37 % too low, so `isSmooth` is false then and the warning always shows.
    package static func weakNeighbourWarnings(rows: [PooledQuantification.Row], fit: EDSFitResult, policy: FitPolicy, axis: EnergyAxis, background: [Double],
                                              isSmooth: Bool) -> [String] {
        let noted = fit.warnings.contains(ContinuumForm.weakLineBiasNote)         // the continuum fits have their own note for Mg and Si beside Al
            && weakLineBiasApplies(groupIDs: fit.groupIDs, values: fit.values, quantified: rows.filter { $0.failure == nil }.map(\.element))
        return rows.compactMap { row in
            guard row.failure == nil, let weak = XRayLines.line(row.groupID)?.energy,
                  let reach = XRayLines.fwhm(resolutionMnKaEV: 130, atEnergy: weak).map({ 4 * $0 }) else { return nil }
            let strong = fit.groupIDs.indices.filter { i in
                guard fit.values[i] > 0, fit.values[i] >= 50 * max(row.net, row.sigma / row.misfitFactor), let e = XRayLines.line(fit.groupIDs[i])?.energy else { return false }
                return e > weak && e - weak <= reach
            }.max { fit.values[$0] < fit.values[$1] }
            guard let s = strong else { return nil }
            let name = fit.groupIDs[s].split(separator: "_").first.map(String.init) ?? fit.groupIDs[s]
            if noted, name == "Al" { return nil }
            let place = "\(row.element) lies on the low-energy side of \(name), whose line is "
                + "\(row.net > 0 ? String(format: "%.0f", fit.values[s] / row.net) + " times" : "much") stronger: "
            if isSmooth {
                // A background off by a share d of its height b in every channel moves a fitted Gaussian's area by d b 2 sqrt(pi) sigma.
                let channel = Int(((weak - axis.offset) / axis.scale).rounded())
                guard background.indices.contains(channel), let fwhm = XRayLines.fwhm(resolutionMnKaEV: 130, atEnergy: weak) else { return nil }
                let error = smoothBackgroundError * background[channel] * 2 * Double.pi.squareRoot() * fwhm / 2.3548 / axis.scale
                guard error > row.sigma else { return nil }
                return place + String(format: "the background under it is known to about %.0f %%, which is %.0f counts here, more than the \u{03C3}",
                                      100 * smoothBackgroundError, error)
            }
            return place + "the background "
                + "model\(policy.lineTail == nil ? " and the tail of the \(name) line" : "") can move \(row.element) by more than its \u{03C3}"
                + (row.element == "Mg" && name == "Al" ? ". The default fit comes closer for Mg beside Al" : "")
        }
    }

    /// The weak-line bias note applies when Al K-alpha is in the fit with a non-zero area AND a quantified Mg or Si K-alpha line
    /// (the neighbourhood the bias was measured in) is fitted: without Al there is no tail to bias the neighbour.
    package static func weakLineBiasApplies(groupIDs: [String], values: [Double], quantified: [String]) -> Bool {
        guard let al = groupIDs.firstIndex(of: "Al_Ka"), values[al] > 0 else { return false }
        return quantified.contains { ($0 == "Mg" || $0 == "Si") && groupIDs.contains($0 + "_Ka") }
    }

    /// The sigma_k sentence from the set itself: flat or per factor, and whether a reference carries 0.
    package static func sigmaKDescription(_ k: KFactorSet) -> String {
        let others = zip(k.elements, k.relativeSigma).filter { $0.0 != k.reference }
        let pct = { (v: Double) in String(format: "%.0f %%", v * 100) }
        let spread: String
        if let first = others.first?.1, others.allSatisfy({ $0.1 == first }) { spread = "\u{03C3}_k \(pct(first)) flat" }
        else { spread = "\u{03C3}_k " + others.map { "\($0.0) \(pct($0.1))" }.joined(separator: ", ") }
        return spread + (k.reference.map { ", 0 on the reference (\($0))" } ?? ", no reference (every factor independent)")
    }

    private static func emptyRow(_ el: String, _ failure: String?) -> PooledQuantification.Row {
        .init(element: el, groupID: "", net: 0, sigma: 0, supported: failure == nil, atBound: false, isReference: false,
              kFreeRatio: nil, kFreeSigma: nil, atomicPercent: nil, atomicSigma: nil, weightPercent: nil, weightSigma: nil,
              atomicTerms: nil, weightTerms: nil, absorptionSpreadAtomic: nil, absorptionSpreadWeight: nil, atomicTermsText: "", weightTermsText: "", failure: failure,
              lineNote: nil)
    }

    // MARK: Absorption preconditions

    package static func geometry(_ meta: SpectrumImageMetadata) -> Result<FourDetectorGeometry, QuantificationRefusal> {
        if meta.origin == .gmsDM4 {
            // A GMS file names one detector: one azimuth, one elevation (`EDS.Detector Info.*`), and the stage tilt (`Microscope
            // Info.Stage Position.Stage Alpha/Beta`), the geometry exSpy's `take_off_angle` computes from (mac4DSTEM#168). Each
            // missing tag is refused by name rather than guessed; a four-segment geometry is never assumed for GMS.
            // DEVIATION from exSpy, registered in docs/parity.md (`take_off_angle` row): exSpy fills a missing tilt, azimuth or
            // elevation from its preferences (0, 0, 35°); SpectroKit refuses by name, as it does for Velox.
            guard meta.alphaTiltDegrees != nil else {
                return .failure(.init("GMS file: no stage tilt (Microscope Info › Stage Position › Stage Alpha), so the absorption geometry is unknown"))
            }
            guard meta.detectors.count == 1, let detector = meta.detectors.first else {
                return .failure(.init("GMS file: no EDS detector geometry (EDS › Detector Info), so the absorption geometry is unknown"))
            }
            guard detector.azimuthDegrees != nil else {
                return .failure(.init("GMS file: no detector azimuth (EDS › Detector Info › Azimuthal angle), so the absorption geometry is unknown"))
            }
            guard detector.elevationDegrees != nil else {
                return .failure(.init("GMS file: no detector elevation (EDS › Detector Info › Elevation angle), so the absorption geometry is unknown"))
            }
        }
        let segs = meta.detectors.map {
            // One GMS detector: its solid angle only weights it against itself, and exSpy's take-off angle has none; a file that
            // states none (real GMS files do not) is weighted 1, which leaves the angle exactly exSpy's.
            DetectorSegment(label: $0.name, azimuthDegrees: $0.azimuthDegrees, elevationDegrees: $0.elevationDegrees,
                            solidAngleSr: $0.solidAngle ?? (meta.origin == .gmsDM4 ? 1 : nil))
        }
        do { return .success(try FourDetectorGeometry(segments: segs, tiltAlphaDegrees: meta.alphaTiltDegrees, tiltBetaDegrees: meta.betaTiltDegrees ?? 0)) }
        catch { return .failure(.init((error as? LocalizedError)?.errorDescription ?? "\(error)")) }
    }

    /// What the absorption correction will do for this method and file: the status for the footer and, when applied,
    /// the geometry and the thickness. Evaluated once, before the abundance, so a refused at% still names it.
    private struct AbsorptionPlan {
        var status: PooledQuantification.AbsorptionStatus
        var geometry: FourDetectorGeometry?
        var thickness: QuantificationMethod.Thickness?
        /// The typed density, g/cm^3; nil is exSpy's mean of the element densities.
        var density: Double?
    }

    /// The density the correction used: the typed one, or the elements' mean at the final composition (exSpy's rule); nil when nothing was corrected.
    private static func absorptionDensity(_ plan: AbsorptionPlan, rows: [PooledQuantification.Row]) -> PooledQuantification.AbsorptionDensity? {
        guard plan.geometry != nil else { return nil }
        if let rho = plan.density { return .init(gPerCm3: rho, source: .typed) }
        guard let t = plan.thickness?.nanometres, let mean = elementMeanDensity(rows, thicknessNm: t) else { return nil }
        let gases = CliffLorimer.gases(rows.map(\.element))
        let share = rows.filter { gases.contains($0.element) }.reduce(0) { $0 + ($1.weightPercent ?? 0) }
        return .init(gPerCm3: mean, source: .meanOfElements, gases: share > gasShareWarningPercent ? gases : [])
    }

    private static func densityText(_ density: PooledQuantification.AbsorptionDensity) -> String {
        switch density.source {
        case .typed: String(format: "density %.4g g/cm\u{00B3} (typed)", density.gPerCm3)
        case .meanOfElements: String(format: "density %.3g g/cm\u{00B3} (weight mean of the elements, exSpy's rule)", density.gPerCm3)
        }
    }

    private static func elementMeanDensity(_ rows: [PooledQuantification.Row], thicknessNm t: Double) -> Double? {
        let wt = rows.compactMap(\.weightPercent)
        guard !wt.isEmpty, wt.count == rows.count, let mt = try? CliffLorimer.massThickness(weightPercent: wt, elements: rows.map(\.element), thicknessNm: t) else { return nil }
        return mt / t * 1e6
    }

    /// The share of gas-forming elements (O, N, F, Cl and the noble gases) above which the elements' mean is doubted, wt%. A stated choice, not a
    /// measurement: the mean is off by at least about this share, so below it the thickness is the larger error.
    package static let gasShareWarningPercent = 5.0

    /// The mean gives O the density of the gas and a metal that of the pure metal. The compound's own can lie on either side: MgO has 3.58 g/cm^3 where the
    /// mean is 1.05, CuO 6.3 where it is 7.1, Fe3O4 5.17 for 5.7.
    private static func densityWarning(_ density: PooledQuantification.AbsorptionDensity) -> String {
        String(format: "the absorption correction took a density of %.3g g/cm\u{00B3}, the elements' mean with %@ as a gas. A compound's own can be far higher "
            + "(MgO) or somewhat lower (CuO), so the correction can be too small or too large. Type the specimen's density",
               density.gPerCm3, density.gases.joined(separator: ", "))
    }

    private static func absorptionPlan(_ method: QuantificationMethod, _ meta: SpectrumImageMetadata,
                                       _ tables: QuantificationTables?) -> AbsorptionPlan {
        guard method.absorptionCorrection else { return AbsorptionPlan(status: .off) }
        let g: FourDetectorGeometry
        switch geometry(meta) {
        case .failure(let e): return AbsorptionPlan(status: .refused(e.reason))
        case .success(let ok): g = ok
        }
        guard let t = method.thickness, t.nanometres > 0, t.nanometres.isFinite, t.sigmaNanometres >= 0, t.sigmaNanometres.isFinite else {
            return AbsorptionPlan(status: .refused("no thickness is typed (nm): type one in the Quantify inspector"))
        }
        if let rho = method.densityGPerCm3, !(rho.isFinite && rho > 0) {
            return AbsorptionPlan(status: .refused("the typed density is not a positive number (g/cm\u{00B3})"))
        }
        guard tables != nil else { return AbsorptionPlan(status: .refused("the mass-absorption table is not available")) }
        let toa = g.segments.map(\.takeOffDegrees)
        let s = String(format: "four-detector weighted transmission, %d segment%@ (take-off %.1f\u{2013}%.1f\u{00B0}), thickness %g \u{00B1} %g nm, badged",
                       g.segments.count, g.segments.count == 1 ? "" : "s", toa.min() ?? 0, toa.max() ?? 0, t.nanometres, t.sigmaNanometres)
        return AbsorptionPlan(status: .applied(s), geometry: g, thickness: t, density: method.densityGPerCm3)
    }

    // MARK: at%

    private struct GeometricMeanGeometry: AbsorptionGeometry {
        let base: FourDetectorGeometry
        func meanTransmission(macM2PerKg: Double, massThickness: Double) -> Double {
            base.geometricMeanTransmission(macM2PerKg: macM2PerKg, massThickness: massThickness)
        }
        var segmentSummary: [(takeOffDegrees: Double, weight: Double)] { base.segmentSummary }
    }

    private static func abundance(
        rows: inout [PooledQuantification.Row], groupIndex: [Int?], fit: EDSFitResult, quantified: [String],
        method: inout QuantificationMethod, plan: AbsorptionPlan, tables: QuantificationTables?, beam: Double,
        referenceElement: String?, policy: AbundancePolicy, kSetOut: inout KFactorSet?, warnings: inout [String]
    ) throws {
        guard quantified.count >= 2 else { throw QuantificationRefusal("at% needs at least two quantified elements.") }
        if let bad = rows.first(where: { $0.failure != nil }) { throw QuantificationRefusal("\(bad.element): \(bad.failure!); every quantified element needs a fitted line.") }
        // Cliff-Lorimer is a K-line k here (the computed k covers K alpha only).
        let idsOK = rows.allSatisfy { $0.groupID == $0.element + "_Ka" }
        guard let ref = referenceElement ?? quantified.first else { throw QuantificationRefusal("No reference element.") }

        // 1. The k source.
        let kSet: KFactorSet
        switch method.kFactorSource {
        case .computed:
            guard let tables else { throw QuantificationRefusal("The computed-k data files are not available in this build.") }
            guard idsOK else {
                let bad = rows.first { $0.groupID != $0.element + "_Ka" }!
                throw QuantificationRefusal("The computed k covers K lines only; \(bad.element) has no fitted K\u{03B1} line (\(bad.groupID)). Type a k for it, or set it to Fit only.")
            }
            var lines: [LineIngredients] = []
            for r in rows {
                guard let e = XRayLines.line(r.groupID)?.energy,
                      let l = LineIngredients.kAlpha(element: r.element, energyKeV: e, weights: tables.weights) else {
                    throw QuantificationRefusal("No K line weights for \(r.element).")
                }
                lines.append(l)
            }
            let computer = ComputedKFactor(cross: tables.cross, yield: tables.krause, efficiency: SDDEfficiency(table: tables.mac, layers: policy.detector), beamEnergyKeV: beam)
            let refIdx = lines.firstIndex { $0.element == ref } ?? 0
            let base = try computer.kFactorSet(lines: lines, reference: refIdx, date: QuantificationMethod.computedKTableIdentity)
            let sig = base.elements.map { $0 == base.reference ? 0 : method.sigmaK }
            guard let s = KFactorSet(kind: .computed, elements: base.elements, values: base.values, source: base.source, date: base.date,
                                     relativeSigma: sig, reference: base.reference) else {
                throw QuantificationRefusal("The computed k-factors could not form a set.")
            }
            kSet = s
            method.useComputedK(sourceDescription: computer.sourceDescription)
        case .typed:
            guard let s = method.typedKFactorSet() else {
                throw QuantificationRefusal("The typed k is incomplete: it needs a source, a date and a positive k for every quantified element.")
            }
            guard quantified.allSatisfy({ s.k($0) != nil }) else { throw QuantificationRefusal("The typed k lacks a value for a quantified element.") }
            kSet = s
        }
        kSetOut = kSet
        let q = rows.map(\.element)
        let kVals = q.map { kSet.k($0)! }
        let kSig = q.map { kSet.relSigma($0) ?? method.sigmaK }

        // 2. Absorption (decided by `absorptionPlan`).
        let geom = plan.geometry, thickness = plan.thickness, density = plan.density
        let energies = rows.map { XRayLines.line($0.groupID)?.energy ?? 0 }

        func evaluate(_ I: [Double], _ k: [Double], t: Double?, geometry g: (any AbsorptionGeometry)?) throws -> (wt: [Double], at: [Double]) {
            let pos = I.map { max($0, 0) }
            let wt: [Double]
            if let g, let t, let tables {
                let setup = AbsorptionSetup(elements: q, lineEnergiesKeV: energies, geometry: g, table: tables.mac)
                let opts = AbsorptionIterationOptions(convergence: policy.absorptionConvergencePercent, maxIterations: policy.absorptionMaxIterations)
                wt = try AbsorptionCorrection.cliffLorimer(intensities: pos, kFactors: k, setup: setup, thicknessNm: t, densityGPerCm3: density,
                                                           options: opts, singleLine: policy.singleLine).composition
            } else {
                wt = try CliffLorimer.weightFractions(intensities: pos, kFactors: k, singleLine: policy.singleLine).map { $0 * 100 }
            }
            return (wt, try CompositionConversion.weightToAtomic(wt, elements: q))
        }

        let I0 = rows.map(\.net)
        let t0 = thickness?.nanometres
        let base: (wt: [Double], at: [Double])
        do { base = try evaluate(I0, kVals, t: t0, geometry: geom) }
        catch { throw QuantificationRefusal((error as? LocalizedError)?.errorDescription ?? "\(error)") }

        // 3. Terms. Covariance of the quantified areas (Poisson-only fallback when the fit's is not finite).
        let n = rows.count
        var cov = [Double](repeating: 0, count: n * n)
        var covOK = true
        for i in 0..<n { for j in 0..<n {
            let c = fit.covariance[groupIndex[i]! * fit.count + groupIndex[j]!]
            if !c.isFinite { covOK = false }
            cov[i * n + j] = c * rows[i].misfitFactor * rows[j].misfitFactor
        } }
        if !covOK {
            warnings.append("the fit covariance is not available; the counting term uses \u{221A}area only")
            cov = [Double](repeating: 0, count: n * n)
            for i in 0..<n { cov[i * n + i] = max(I0[i], 0) * rows[i].misfitFactor * rows[i].misfitFactor }
        }
        func f(_ I: [Double], _ k: [Double], t: Double? = t0, g: (any AbsorptionGeometry)? = geom) -> (wt: [Double], at: [Double])? {
            try? evaluate(I, k, t: t, geometry: g)
        }
        // counting: J C J^T by central differences on each area.
        var jAt = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)   // [output i][input j]
        var jWt = jAt
        var countingFailed = false, kFailed = false, thicknessFailed = false
        for j in 0..<n {
            let h = max(policy.derivativeRelativeStep * max(I0[j], 1), 1e-9)
            var lo = I0, hi = I0
            lo[j] = max(I0[j] - h, 0); hi[j] = I0[j] + h
            guard hi[j] > lo[j] else { continue }
            // A perturbed quantification that fails leaves this area's share unknown: the counting sigma is not given (it was 0).
            guard let a = f(hi, kVals), let b = f(lo, kVals) else { countingFailed = true; continue }
            for i in 0..<n {
                jAt[i][j] = (a.at[i] - b.at[i]) / (hi[j] - lo[j])
                jWt[i][j] = (a.wt[i] - b.wt[i]) / (hi[j] - lo[j])
            }
        }
        func quad(_ J: [Double]) -> Double {
            var s = 0.0
            for a in 0..<n { for b in 0..<n { s += J[a] * cov[a * n + b] * J[b] } }
            return max(s, 0).squareRoot()
        }
        // k: each non-reference k moved by its sigma, in quadrature.
        var kAt = [Double](repeating: 0, count: n), kWt = kAt
        for j in 0..<n where kSig[j] > 0 {
            var up = kVals, dn = kVals
            up[j] *= 1 + kSig[j]; dn[j] *= max(1 - kSig[j], 1e-6)
            guard let a = f(I0, up), let b = f(I0, dn) else { kFailed = true; continue }
            for i in 0..<n {
                kAt[i] += pow((a.at[i] - b.at[i]) / 2, 2)
                kWt[i] += pow((a.wt[i] - b.wt[i]) / 2, 2)
            }
        }
        // absorption (weighted vs geometric mean) and thickness.
        var absAt = [Double](repeating: 0, count: n), absWt = absAt
        var thAt = absAt, thWt = absAt
        if let g = geom, let t = thickness {
            if let gm = f(I0, kVals, g: GeometricMeanGeometry(base: g)) {
                for i in 0..<n { absAt[i] = abs(gm.at[i] - base.at[i]); absWt[i] = abs(gm.wt[i] - base.wt[i]) }
            }
            for i in 0..<n {
                // A failed evaluation leaves the thickness term unknown (NaN), never 0, which understated the sigma.
                thAt[i] = (try? ThicknessPropagation.sigma(at: t.nanometres, sigmaNm: t.sigmaNanometres) { tt in try evaluate(I0, kVals, t: tt, geometry: g).at[i] }) ?? .nan
                thWt[i] = (try? ThicknessPropagation.sigma(at: t.nanometres, sigmaNm: t.sigmaNanometres) { tt in try evaluate(I0, kVals, t: tt, geometry: g).wt[i] }) ?? .nan
                if thAt[i].isNaN || thWt[i].isNaN { thicknessFailed = true }
            }
        }
        for (failed, term) in [(countingFailed, "counting"), (kFailed, "k-factor"), (thicknessFailed, "thickness")] where failed {
            warnings.append("the \(term) uncertainty could not be evaluated (a perturbed quantification failed), so the \u{03C3} is not given")
        }
        let absorbed = geom != nil
        let thicknessSigmaTyped = (thickness?.sigmaNanometres ?? 0) > 0
        func text(_ terms: SigmaTerms, _ total: Double, _ unit: String, spread: Double?) -> String {
            var parts = ["counting \(pct(terms[.counting]))", "k \(pct(terms[.k]))"]
            if absorbed { parts.append(thicknessSigmaTyped ? "thickness \(pct(terms[.thickness]))" : "thickness \u{03C3} not typed") }
            var t = parts.joined(separator: " \u{2295} ") + " = \(pct(terms.combined)) \u{2192} \u{00B1}\(String(format: "%.2g", total)) \(unit)"
            if absorbed, let spread { t += " \u{00B7} absorption model spread (AM vs GM) \(pct(spread)), not in the total" }
            else { t += " \u{00B7} absorption not applied" }
            return t
        }
        for i in 0..<n {
            let a = base.at[i], w = base.wt[i]
            func rel(_ x: Double, _ v: Double) -> Double { v > 0 ? x / v : 0 }
            let aCount = countingFailed ? .nan : quad(jAt[i]), wCount = countingFailed ? .nan : quad(jWt[i])
            if kFailed { kAt[i] = .nan; kWt[i] = .nan }
            let aTerms = SigmaTerms(counting: rel(aCount, a), k: rel(kAt[i].squareRoot(), a), absorption: 0, thickness: rel(thAt[i], a))
            let wTerms = SigmaTerms(counting: rel(wCount, w), k: rel(kWt[i].squareRoot(), w), absorption: 0, thickness: rel(thWt[i], w))
            let aSig = aTerms.combined * a, wSig = wTerms.combined * w
            rows[i].atomicPercent = a; rows[i].atomicSigma = aSig; rows[i].atomicTerms = aTerms
            rows[i].weightPercent = w; rows[i].weightSigma = wSig; rows[i].weightTerms = wTerms
            if absorbed { rows[i].absorptionSpreadAtomic = rel(absAt[i], a); rows[i].absorptionSpreadWeight = rel(absWt[i], w) }
            rows[i].atomicTermsText = text(aTerms, aSig, "at%", spread: rows[i].absorptionSpreadAtomic)
            rows[i].weightTermsText = text(wTerms, wSig, "wt%", spread: rows[i].absorptionSpreadWeight)
        }
    }

    private static func pct(_ v: Double) -> String { v.isNaN ? "not given" : String(format: "%.1f %%", v * 100) }
}
