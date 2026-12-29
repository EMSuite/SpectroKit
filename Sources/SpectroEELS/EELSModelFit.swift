//
//  EELSModelFit.swift
//  Role: exSpy's EELS model (`exspy/models/eelsmodel.py` at 7185a4d1) on the dft GOS tables: a power-law background plus the cross sections of
//        the requested edges, fitted per pixel (docs/design/eels-chain.md section 6.2). `two_area_background_estimation`,
//        `fit_background`, `smart_fit` and the low-loss convolution of the edge components are ported; `quantify` is `EELSModelResult.quantifyText`.
//
//  DEVIATION (exSpy): `Model1D.fit` is an unbounded Levenberg-Marquardt that stops short of the minimum (the EDX precedent, `LeastSquaresFit`:
//  1e-4 relative). The model is linear in the background amplitude A and the edge intensities for a fixed exponent r, so each pixel is solved
//  by variable projection: non-negative least squares for A and the intensities at each r, a grid over `exponentRange` and Brent's minimiser
//  for r. The cascade of `smart_fit` (background, then edges one at a time) only seeds LM; its last stage is the whole model over the whole
//  range, which is the one minimum solved here (the last channel is left out, as exSpy's `value_range_to_indices(start, axis end)` does).
//  Shells of one element and one family (K, L) share one intensity: exSpy's twins, the lexicographically last name the master.
//

import Accelerate
import Foundation
import SpectroCore

/// What to fit and where.
public struct EELSModelOptions: Sendable, Equatable {
    /// exSpy `start_energy`: the first energy of the fit; nil is the axis start.
    public var startEnergyEV: Double? = nil
    /// exSpy `_preedge_safe_window_width`: the pre-edge window ends this far below the first edge.
    public var preEdgeSafeWindowEV: Double = 2
    /// The power-law exponent r is searched in this range. exSpy's is unbounded; a fit that ends on a bound is flagged (`exponentAtBound`).
    public var exponentRange: ClosedRange<Double> = 0 ... 10
    /// Per-edge windows only: each fitted edge (amplitude times its cross section on every channel) is subtracted from the spectrum before the
    /// next edge's background and amplitude are fitted. Off by default: on three measured GMS maps of a-C films the convolved C K model, fitted on its
    /// 30 eV signal window, overshoots the data 150 eV further up and leaves O K nothing to fit (2026-10-23); the planted tests hold the on case.
    public var stripPrecedingEdges: Bool = false
    public init(startEnergyEV: Double? = nil, preEdgeSafeWindowEV: Double = 2, exponentRange: ClosedRange<Double> = 0 ... 10, stripPrecedingEdges: Bool = false) {
        self.startEnergyEV = startEnergyEV; self.preEdgeSafeWindowEV = preEdgeSafeWindowEV; self.exponentRange = exponentRange
        self.stripPrecedingEdges = stripPrecedingEdges
    }
}

/// One edge's amount at one pixel.
public struct EdgeIntensityPixel: Sendable, Equatable, Codable {
    /// exSpy's `intensity.value`: the factor on the cross section (barn per eV) in the model; counts per channel are `intensity` x the cross
    /// section x the channel width, times the low-loss counts convolved in when a low loss is given. nil with `unavailable`.
    public let intensity: Double?
    /// Atoms per nm^2: with a low loss the intensity is the areal density in atoms per barn (the low-loss counts carry the dose), and 1 barn is
    /// 1e-10 nm^2. nil without a low loss (the dose is unknown).
    public let arealDensityPerNM2: Double?
    public let unavailable: EELSUnavailable?
    /// The 1 sigma of `intensity`, in the same units, from the per-edge windowed fit's error propagation under Poisson counts: the signal
    /// window's counting noise plus the background power law's (A, r) covariance (the concept behind Egerton's h factor), each multiplied by the
    /// reduced chi-squared of its own window where that is above 1, so the sigma grows when the model does not fit. HyperSpy scales the variance of
    /// every least-squares fit so (`BaseModel._calculate_parameter_std`); unlike there, a chi-squared below 1 does not shrink it. It is the sigma
    /// of the unclamped estimator (an intensity clamped at 0 keeps the unclamped estimator's sigma), and it assumes the counts are
    /// raw detected counts (variance = mean). nil on the joint (non-windowed) fit, wherever `intensity` is nil (failed or masked pixels), and
    /// for every edge after the first when `EELSModelOptions.stripPrecedingEdges` is on (the stripped spectrum is not Poisson and the earlier
    /// edge's error is not carried). On a convolved fit the areal density's sigma is `intensityStd` x 1e10. `validation: "none"`.
    public let intensityStd: Double?
    /// How well the edge fits on its signal window: Pearson's reduced chi-squared of the counts against background plus edge. About 1 for raw counts and a
    /// right model; `intensityStd` holds its square root where it is above 1. nil wherever `intensityStd` is, and in results saved before it existed.
    /// (Short names and `Float`: a map's file holds them for every pixel and edge.)
    public let signalChi2: Float?
    /// The same for the power law on the edge's background window.
    public let backgroundChi2: Float?
    /// Whether the counts on the signal window miss the model by more than noise explains, the background's own error included: a right model does so about
    /// once in 500 times, unless noise drives its exponent onto a bound (`EELSModelResult.exponentAtBound`): then the fitted background is wrong and the
    /// warning due. nil as `signalChi2`; a window without counts gives false. In words: `EELSModelResult.fitWarnings(pixel:)`.
    public let signalMisfit: Bool?
    /// The same for the background window.
    public let backgroundMisfit: Bool?
    init(intensity: Double?, arealDensityPerNM2: Double?, unavailable: EELSUnavailable?, intensityStd: Double? = nil, signalChi2: Float? = nil,
         backgroundChi2: Float? = nil, signalMisfit: Bool? = nil, backgroundMisfit: Bool? = nil) {
        self.intensity = intensity; self.arealDensityPerNM2 = arealDensityPerNM2; self.unavailable = unavailable; self.intensityStd = intensityStd
        self.signalChi2 = signalChi2; self.backgroundChi2 = backgroundChi2
        self.signalMisfit = signalMisfit; self.backgroundMisfit = backgroundMisfit
    }
}

/// The fit of an image: per pixel and edge.
///
/// `Codable`, to keep a finished fit with its file. The cross sections and the low loss it was made with are not stored, so a result read back
/// has every value and no curve: `modelCurve(pixel:)` is nil there. Reading refuses a result whose lists do not fit its image.
///
/// Files hold this, so the names of the stored properties, of `EELSUnavailable`'s cases and of the types inside stay as they are, and a property
/// added later is read as optional. There is no version number here: the app's file carries one.
public struct EELSModelResult: Sendable, Codable {
    public let nx: Int
    public let ny: Int
    /// The masters, in onset order; each stands for every shell of its element and family (`shells`).
    public let edges: [CoreLossEdge]
    public let shells: [[CoreLossEdge]]
    /// `pixels[pixel][edge]`.
    public let pixels: [[EdgeIntensityPixel]]
    /// The fitted power law per pixel (A in exSpy's units: per eV, so a channel holds A x E^-r x channel width); nil where the fit failed.
    public let backgrounds: [PowerLawParameters?]
    /// True where an exponent ended on a bound of `exponentRange`, whichever edge's it is: `exponentAtBound(pixel:edge:)` names the edge.
    public let exponentAtBound: [Bool]
    /// The sum of squared residuals over the fit window, per pixel.
    public let residualSumOfSquares: [Double?]
    /// The energies the fit used, and the pre-edge window `fitBackground` used.
    public let windowEV: ClosedRange<Double>
    public let preEdgeWindowEV: ClosedRange<Double>
    public let convolved: Bool
    public let methodName: String
    public let validation: String
    fileprivate var basis: EELSEdgeBasis?
    /// Set by a fit with per-edge windows (`EELSModelFit.fit(edgeWindows:)`), nil for the one-range joint fit. One entry per `edges`.
    public internal(set) var edgeWindows: [EdgeWindows]? = nil
    /// The signal window each edge was fitted on, as the channels it holds (eV); nil without per-edge windows.
    public internal(set) var fitRangeEV: [ClosedRange<Double>]? = nil
    /// `edgeBackgrounds[pixel][edge]`: the power law fitted on each edge's own background window(s); nil without per-edge windows
    /// (`backgrounds` then holds the first edge's).
    public internal(set) var edgeBackgrounds: [[PowerLawParameters?]]? = nil
    /// Per-edge windows: whether each edge was stripped before the next (`EELSModelOptions.stripPrecedingEdges`).
    public internal(set) var strippedPrecedingEdges = false
    /// Per-edge windows: the range the exponents were searched in; nil without them and in results saved before it was kept.
    public internal(set) var exponentRange: ClosedRange<Double>? = nil
    fileprivate var signalRows: [Range<Int>] = []

    /// The background exponent r of one edge at one pixel; nil without per-edge windows or where the fit failed.
    public func exponent(pixel: Int, edge: Int) -> Double? {
        guard let eb = edgeBackgrounds, pixel >= 0, pixel < eb.count, edge >= 0, edge < eb[pixel].count else { return nil }
        return eb[pixel][edge]?.r
    }

    /// Whether the background's exponent of one edge at one pixel ended on a bound of the range it was searched in. False where the background came out empty,
    /// which has no slope. The joint fit has one background for all its edges and gives each the same answer. A result with per-edge windows that was saved
    /// before `exponentRange` was kept cannot tell which of several edges the pixel's flag is for, and says false for all; with one edge it is that one.
    public func exponentAtBound(pixel: Int, edge: Int) -> Bool {
        guard pixels.indices.contains(pixel), edges.indices.contains(edge), exponentAtBound.indices.contains(pixel), exponentAtBound[pixel] else { return false }
        guard let own = edgeBackgrounds.map({ $0[pixel][edge] }) ?? backgrounds[pixel], own.a > 0 else { return false }
        guard edgeBackgrounds != nil else { return true }
        return exponentRange.map { EELSModelFit.endsOnBound(own.r, of: $0) } ?? (edges.count == 1)
    }

    /// What has to be said about one edge's intensity at one pixel, a sentence each, to be shown with the number:
    /// - that the model misses the counts of the signal window, the background window or both by more than their noise. The enlarged sigma takes the misfit
    ///   as random from channel to channel (HyperSpy's rule), and a peak or a hidden edge the model lacks is not, so the intensity can be further off than it
    ///   says. `rawCounts: false`, for a deconvolved or scaled spectrum, leaves this sentence out: the test takes the counts' own noise.
    /// - that the background's exponent ended on a bound: the sigma then leaves the slope's error out.
    /// - that the background came out empty under an edge that did not: nothing was taken off, and the sigma holds little or no error for it.
    /// Empty where there is no sigma to speak of: the joint fit, an edge after a stripped one, a pixel without counts. A result saved before the test
    /// existed (`signalMisfit` is nil) has no sentence of the first kind.
    public func fitWarnings(pixel: Int, edge: Int, rawCounts: Bool = true) -> [String] {
        guard pixels.indices.contains(pixel), edges.indices.contains(edge), pixels[pixel][edge].intensityStd != nil else { return [] }
        let value = pixels[pixel][edge], name = "\(edges[edge].element) \(edges[edge].subshell)"
        var out: [String] = []
        let missed = [("signal", value.signalMisfit, value.signalChi2), ("background", value.backgroundMisfit, value.backgroundChi2)].compactMap { window, misfit, chi -> (window: String, size: String, chi: Float)? in
            guard rawCounts, misfit == true, let chi else { return nil }
            return ("in the \(window) window", chi < 1.5 ? "little in each channel, but over many together"
                : "\u{03C7}\u{00B2}/dof " + String(format: chi >= 1e5 ? "%.1e" : chi >= 10 ? "%.0f" : "%.1f", chi), chi)
        }
        if !missed.isEmpty {
            let windows = missed.count == 1 ? "\(missed[0].window) by more than their noise (\(missed[0].size))"
                : missed.map { "\($0.window) (\($0.size))" }.joined(separator: " and ") + " by more than their noise"
            out.append("\(name): the fit misses the counts \(windows). "
                + (missed.contains { $0.chi >= 1.1 } ? "The \u{03C3} was enlarged for it, but the value can be off by more. " : "The \u{03C3} does not hold this: the value can be off by more. ")
                + "Look for a missing edge or peak, or move the windows")
        }
        if exponentAtBound(pixel: pixel, edge: edge) {
            out.append("\(name): the background's exponent ended on the limit of its range, so the \u{03C3} leaves the error of the slope "
                + "out and can be far too small. Widen the background window")
        } else if let below = edgeBackgrounds?[pixel][edge], below.a <= 0, (value.intensity ?? 0) > 0 {
            out.append("\(name): the fit found no background in its background window, so none was taken off, and the \u{03C3} leaves that out. "
                + "Widen the background window, or add up more pixels")
        }
        return out
    }

    /// The sentences of every edge at one pixel, in the order of `edges` (`fitWarnings(pixel:edge:rawCounts:)`).
    public func fitWarnings(pixel: Int, rawCounts: Bool = true) -> [String] {
        edges.indices.flatMap { fitWarnings(pixel: pixel, edge: $0, rawCounts: rawCounts) }
    }

    /// exSpy's `quantify()` text for one pixel's masters: `Elem.\tIntensity`, element symbols (and `Element_Shell` where one element has several
    /// independent edges), six decimals.
    public func quantifyText(pixel: Int) -> String {
        guard pixel >= 0, pixel < pixels.count else { return "\nAbsolute quantification:\nElem.\tIntensity\n" }
        var perElement: [(element: String, labels: [(String, Double)])] = []
        for (g, edge) in edges.enumerated() {
            guard let v = pixels[pixel][g].intensity else { continue }
            let label = edge.element + "_" + edge.subshell
            if let i = perElement.firstIndex(where: { $0.element == edge.element }) { perElement[i].labels.append((label, v)) }
            else { perElement.append((edge.element, [(label, v)])) }
        }
        var text = "\nAbsolute quantification:\nElem.\tIntensity\n"
        for e in perElement {
            if e.labels.count == 1 { text += "\(e.element)\t\(String(format: "%f", e.labels[0].1))\n" }
            else { for l in e.labels { text += "\(l.0)\t\(String(format: "%f", l.1))\n" } }
        }
        return text
    }

    /// The fitted model at one pixel over the whole core-loss axis (background plus every edge, with the low-loss convolution when one was given),
    /// as exSpy's `as_signal()`. nil where the fit failed, and on a result that was read back (its cross sections are not stored).
    public func modelCurve(pixel: Int) -> [Double]? {
        guard let basis, pixel >= 0, pixel < pixels.count, let bg = backgrounds[pixel] else { return nil }
        if let eb = edgeBackgrounds {
            // per-edge windows: each edge's background plus its amplitude, inside its own signal window; zero elsewhere
            var curve = [Double](repeating: 0, count: basis.channels)
            for g in 0 ..< edges.count {
                guard let intensity = pixels[pixel][g].intensity, let b = eb[pixel][g] else { return nil }
                let rows = signalRows[g]
                let column = basis.column(group: g, pixel: pixel, rows: rows)
                for (i, k) in rows.enumerated() { curve[k] = b.a * Libm.pow(basis.energies[k], -b.r) * basis.scale + intensity * column[i] }
                for h in 0 ..< g where strippedPrecedingEdges {                 // the earlier edges' tails under this window (the background was fitted without them)
                    guard let ih = pixels[pixel][h].intensity, ih > 0 else { continue }
                    let tail = basis.column(group: h, pixel: pixel, rows: rows)
                    for (i, k) in rows.enumerated() { curve[k] += ih * tail[i] }
                }
            }
            return curve
        }
        var curve = [Double](repeating: 0, count: basis.channels)
        for k in 0 ..< basis.channels where basis.energies[k] > 0 { curve[k] = bg.a * Libm.pow(basis.energies[k], -bg.r) * basis.scale }   // PowerLaw is 0 at E <= 0 (left_cutoff)
        for g in 0 ..< edges.count {
            guard let intensity = pixels[pixel][g].intensity else { return nil }
            let column = basis.column(group: g, pixel: pixel, rows: 0 ..< basis.channels)
            for k in 0 ..< basis.channels { curve[k] += intensity * column[k] }
        }
        return curve
    }
}

extension EELSModelResult {
    private enum CodingKeys: String, CodingKey {        // not `basis` and `signalRows`: only `modelCurve(pixel:)` reads them
        case nx, ny, edges, shells, pixels, backgrounds, exponentAtBound, residualSumOfSquares, windowEV, preEdgeWindowEV, convolved, methodName
        case validation, edgeWindows, fitRangeEV, edgeBackgrounds, strippedPrecedingEdges, exponentRange
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            nx: c.decode(Int.self, forKey: .nx), ny: c.decode(Int.self, forKey: .ny), edges: c.decode([CoreLossEdge].self, forKey: .edges),
            shells: c.decode([[CoreLossEdge]].self, forKey: .shells), pixels: c.decode([[EdgeIntensityPixel]].self, forKey: .pixels),
            backgrounds: c.decode([PowerLawParameters?].self, forKey: .backgrounds), exponentAtBound: c.decode([Bool].self, forKey: .exponentAtBound),
            residualSumOfSquares: c.decode([Double?].self, forKey: .residualSumOfSquares),
            windowEV: c.decode(ClosedRange<Double>.self, forKey: .windowEV), preEdgeWindowEV: c.decode(ClosedRange<Double>.self, forKey: .preEdgeWindowEV),
            convolved: c.decode(Bool.self, forKey: .convolved), methodName: c.decode(String.self, forKey: .methodName),
            validation: c.decode(String.self, forKey: .validation), basis: nil,
            edgeWindows: c.decodeIfPresent([EdgeWindows].self, forKey: .edgeWindows),
            fitRangeEV: c.decodeIfPresent([ClosedRange<Double>].self, forKey: .fitRangeEV),
            edgeBackgrounds: c.decodeIfPresent([[PowerLawParameters?]].self, forKey: .edgeBackgrounds),
            strippedPrecedingEdges: c.decode(Bool.self, forKey: .strippedPrecedingEdges),
            exponentRange: c.decodeIfPresent(ClosedRange<Double>.self, forKey: .exponentRange))
        let count = pixels.count, m = edges.count
        // Every pixel has each edge, with an amount or the reason there is none.
        guard holdsImage(nx: nx, ny: ny, count: count), holdEdges(edges, shells: shells), backgrounds.count == count, exponentAtBound.count == count,
              residualSumOfSquares.count == count,
              pixels.allSatisfy({ $0.count == m && $0.allSatisfy { ($0.intensity == nil) == ($0.unavailable != nil) } }),
              edgeWindows.map({ $0.count == m }) ?? true, fitRangeEV.map({ $0.count == m }) ?? true,
              edgeBackgrounds.map({ $0.count == count && $0.allSatisfy { $0.count == m } }) ?? true else { throw doesNotFit(decoder) }
    }
}

/// Whether `count` pixels fill an image of `nx` x `ny`.
func holdsImage(nx: Int, ny: Int, count: Int) -> Bool {
    let (pixels, overflow) = nx.multipliedReportingOverflow(by: ny)
    return nx > 0 && ny > 0 && !overflow && pixels == count
}

/// Whether a fit has edges, each with its shells.
func holdEdges(_ edges: [CoreLossEdge], shells: [[CoreLossEdge]]) -> Bool {
    !edges.isEmpty && shells.count == edges.count && shells.allSatisfy { !$0.isEmpty }
}

/// A stored fit whose lists do not fit its image.
func doesNotFit(_ decoder: any Decoder) -> DecodingError {
    .dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "The stored fit's lists do not fit its image."))
}

/// The edge columns of a model: the cross sections summed over a group's shells, on the core-loss axis (direct) or convolved with a pixel's low loss.
struct EELSEdgeBasis: Sendable {
    let channels: Int
    let scale: Double
    let energies: [Double]
    let groups: Int
    let direct: [[Double]]                  // [group][channel], times the channel width; empty when convolved
    let kernels: [[Double]]                 // [group][convolution channel]; empty when direct
    let lowLossChannels: Int
    let reversedLowLoss: [Double]           // pixel-major, reversed per pixel
    let lowLossPixels: Int

    init(axis: EELSAxis, groups: [[CoreLossEdge]], microscope: EELSMicroscope, lowLoss: LowLossSpectrumImage?) throws {
        guard microscope.beamEnergyKeV > 0, microscope.collectionMrad > 0, microscope.convergenceMrad >= 0,
              microscope.beamEnergyKeV.isFinite, microscope.collectionMrad.isFinite, microscope.convergenceMrad.isFinite else {
            throw EELSModelError.invalidMicroscope
        }
        channels = axis.size; scale = axis.scale; self.groups = groups.count
        let n = axis.size
        let localEnergies = (0 ..< n).map { axis.energy(ofChannel: $0) }
        energies = localEnergies
        var sections: [[EdgeCrossSection]] = []
        for shells in groups {
            var row: [EdgeCrossSection] = []
            for shell in shells {
                guard let table = GOSTable.bundled(shell) else { throw EELSModelError.edgeNotBundled(shell.description) }
                guard let xs = EdgeCrossSection(table: table, beamEnergyKeV: microscope.beamEnergyKeV, convergenceMrad: microscope.convergenceMrad,
                                                collectionMrad: microscope.collectionMrad) else {
                    throw EELSModelError.crossSectionFailed(shell.description)
                }
                row.append(xs)
            }
            sections.append(row)
        }
        if let ll = lowLoss {
            let llAxis = try EELSAxis(offset: ll.energyOffsetEV, scale: ll.energyScaleEV, size: ll.channels)
            guard abs(ll.energyScaleEV - axis.scale) <= 1e-9 * axis.scale else {
                throw EELSModelError.lowLossScaleMismatch(coreEV: axis.scale, lowEV: ll.energyScaleEV)
            }
            guard let j0 = llAxis.channel(ofEnergy: 0) else { throw EELSModelError.lowLossAxisHasNoZero }
            let g = ll.channels
            let offsetIndex = g - j0 - 1
            let size = n + g - 1
            // np.linspace(offset - offset_index * scale, offset + scale * (size - 1 - offset_index), size)
            let start = axis.offset - Double(offsetIndex) * axis.scale
            let stop = axis.offset + axis.scale * Double(size - 1 - offsetIndex)
            let step = size > 1 ? (stop - start) / Double(size - 1) : 0
            let convAxis = (0 ..< size).map { i in i == size - 1 && size > 1 ? stop : Double(i) * step + start }
            kernels = sections.map { row in
                var sum = [Double](repeating: 0, count: size)
                for xs in row { let f = xs.differential(convAxis); for i in 0 ..< size { sum[i] += f[i] } }
                return sum
            }
            direct = []
            lowLossChannels = g
            lowLossPixels = ll.pixelCount
            let llCounts = ll.storedCounts
            var reversed = [Double](repeating: 0, count: llCounts.count)
            for p in 0 ..< ll.pixelCount { for j in 0 ..< g { reversed[p * g + j] = llCounts[p * g + g - 1 - j] } }
            reversedLowLoss = reversed
        } else {
            direct = sections.map { row in
                var sum = [Double](repeating: 0, count: n)
                for xs in row { let f = xs.differential(localEnergies); for i in 0 ..< n { sum[i] += f[i] } }
                return sum.map { $0 * axis.scale }
            }
            kernels = []
            lowLossChannels = 0
            lowLossPixels = 0
            reversedLowLoss = []
        }
    }

    var convolved: Bool { !kernels.isEmpty }

    /// Group `g`'s column over `rows` for `pixel`: cross section x channel width, or `np.convolve(low loss, kernel, "valid")` x channel width.
    func column(group g: Int, pixel: Int, rows: Range<Int>) -> [Double] {
        if !convolved { return Array(direct[g][rows]) }
        var out = [Double](repeating: 0, count: rows.count)
        let n = lowLossChannels
        reversedLowLoss.withUnsafeBufferPointer { ll in
            kernels[g].withUnsafeBufferPointer { kernel in
                for (i, k) in rows.enumerated() {
                    var dot = 0.0
                    vDSP_dotprD(ll.baseAddress! + pixel * n, 1, kernel.baseAddress! + k, 1, &dot, vDSP_Length(n))
                    out[i] = dot * scale
                }
            }
        }
        return out
    }
}

public enum EELSModelFit {
    public static let methodName = "EELS edge model: power law + dft GOS edges, non-negative least squares with the exponent by Brent's method"

    // MARK: Public entry points

    /// The model fit (exSpy `create_model(...)` then `fit(kind="smart")`) of every pixel not masked out (`mask[p] == true` fits, false skips).
    ///
    /// With `edgeWindows` (one per fitted edge, i.e. per entry of the result's `edges`, in onset order; `options.startEnergyEV` and the
    /// pre-edge safe window are not used) the fit is a per-edge sequence instead of the one joint model: each edge's background is a power law
    /// fitted (non-negative least squares, exponent by Brent) on its own background window(s), extrapolated under its signal window, and the
    /// edge's intensity is the cross-section column fitted on the background-subtracted signal window. Signal windows that share energies are
    /// refused. This is the field's per-edge convention (GMS, eels.info), not exSpy's; `validation: "none"`. The same call is the per-pixel
    /// map: every pixel gets every edge's intensity and its own r (`EELSModelResult.exponent(pixel:edge:)`). Without `edgeWindows` nothing changes.
    ///
    /// The edges are fitted in onset order and each is stripped before the next: once edge i has its background (on its window) and its amplitude
    /// (on its signal window), amplitude x cross section, on every channel to the end of the range (the cross section's own tail beyond the signal
    /// window), is subtracted from a working copy of the spectrum, and edge i+1's power law and amplitude are fitted on that copy. Without it the
    /// next edge's background window lies in the earlier edge's tail, the fresh power law there is too steep and runs above the data under the
    /// next edge, and its non-negative amplitude clamps to 0 (N K behind C K on real files). The reported intensities are the amplitudes.
    public static func fit(
        coreLoss: CoreLossSpectrumImage, edges: [CoreLossEdge], microscope: EELSMicroscope, lowLoss: LowLossSpectrumImage? = nil,
        mask: PixelMask? = nil, options: EELSModelOptions = .init(), edgeWindows: [EdgeWindows]? = nil,
        cancelled: @Sendable () -> Bool = SpectroCancellation.task, progress: (@Sendable (Double) -> Void)? = nil
    ) throws -> EELSModelResult {
        if let edgeWindows {
            return try fitWindowed(coreLoss: coreLoss, edges: edges, microscope: microscope, lowLoss: lowLoss, mask: mask, options: options,
                                   windows: edgeWindows, cancelled: cancelled, progress: progress)
        }
        let setup = try prepare(coreLoss: coreLoss, edges: edges, options: options, mask: mask, lowLoss: lowLoss)
        let basis = try EELSEdgeBasis(axis: setup.axis, groups: setup.groups.map(\.shells), microscope: microscope, lowLoss: lowLoss)
        let np = coreLoss.pixelCount, n = coreLoss.channels, m = setup.groups.count
        let rows = setup.start ..< (n - 1)                               // the last stage of smart_fit: [start, axis end), the end channel excluded
        let slots = EELSSlots<PixelFit?>(count: np, initial: nil)
        let logE = rows.map { log(basis.energies[$0]) }
        let counts = coreLoss.storedCounts                              // read a pixel at a time, never widened whole (SpectroKit#97)
        do {
            try EELSParallel.forEachPixel(count: np, cancelled: cancelled, progress: progress) { p in
                if let mask, !mask[p] { slots.set(p, PixelFit(failure: .masked)); return }
                let y = counts.row(start: p * n + rows.lowerBound, count: rows.count)
                var columns = [[Double]](repeating: [], count: m)
                for g in 0 ..< m { columns[g] = basis.column(group: g, pixel: p, rows: rows) }
                slots.set(p, solve(y: y, logE: logE, scale: basis.scale, edgeColumns: columns, range: options.exponentRange))
            }
        }
        var pixels: [[EdgeIntensityPixel]] = []
        var backgrounds: [PowerLawParameters?] = [], atBound: [Bool] = [], rss: [Double?] = []
        for p in 0 ..< np {
            let f = slots[p]!
            if let why = f.failure {
                pixels.append([EdgeIntensityPixel](repeating: EdgeIntensityPixel(intensity: nil, arealDensityPerNM2: nil, unavailable: why), count: m))
                backgrounds.append(nil); atBound.append(false); rss.append(nil)
                continue
            }
            pixels.append((0 ..< m).map { g in
                let v = f.intensities[g]
                return EdgeIntensityPixel(intensity: v, arealDensityPerNM2: basis.convolved ? v * 1e10 : nil, unavailable: nil)
            })
            backgrounds.append(PowerLawParameters(a: f.a, r: f.r)); atBound.append(f.atBound); rss.append(f.rss)
        }
        return EELSModelResult(
            nx: coreLoss.nx, ny: coreLoss.ny, edges: setup.groups.map(\.master), shells: setup.groups.map(\.shells), pixels: pixels,
            backgrounds: backgrounds, exponentAtBound: atBound, residualSumOfSquares: rss,
            windowEV: setup.axis.energy(ofChannel: rows.lowerBound) ... setup.axis.energy(ofChannel: rows.upperBound - 1),
            preEdgeWindowEV: setup.axis.energy(ofChannel: setup.start) ... setup.axis.energy(ofChannel: setup.preEdgeEnd - 1),
            convolved: basis.convolved, methodName: methodName, validation: "none", basis: basis)
    }

    /// exSpy `fit_background()`: the power law alone over the pre-edge window `[start, first edge - safe window)`. nil where the fit failed.
    public static func fitBackground(
        coreLoss: CoreLossSpectrumImage, edges: [CoreLossEdge], options: EELSModelOptions = .init(), mask: PixelMask? = nil,
        cancelled: @Sendable () -> Bool = SpectroCancellation.task, progress: (@Sendable (Double) -> Void)? = nil
    ) throws -> [PowerLawParameters?] {
        let setup = try prepare(coreLoss: coreLoss, edges: edges, options: options, mask: mask, lowLoss: nil)
        let np = coreLoss.pixelCount, n = coreLoss.channels
        let rows = setup.start ..< setup.preEdgeEnd
        let logE = rows.map { log(setup.axis.energy(ofChannel: $0)) }
        let slots = EELSSlots<PowerLawParameters?>(count: np, initial: nil)
        let counts = coreLoss.storedCounts
        do {
            try EELSParallel.forEachPixel(count: np, cancelled: cancelled, progress: progress) { p in
                if let mask, !mask[p] { return }
                let y = counts.row(start: p * n + rows.lowerBound, count: rows.count)
                let f = solve(y: y, logE: logE, scale: setup.axis.scale, edgeColumns: [], range: options.exponentRange)
                if f.failure == nil { slots.set(p, PowerLawParameters(a: f.a, r: f.r)) }
            }
        }
        return slots.values
    }

    /// exSpy `two_area_background_estimation()`: A and r from the two-area method over `[start, first edge - safe window]`. nil where it cannot answer.
    /// `cancelled` is asked every 4096 pixels; true throws `SpectroCancelled` and nothing is returned.
    public static func twoAreaBackground(
        coreLoss: CoreLossSpectrumImage, edges: [CoreLossEdge], options: EELSModelOptions = .init(), mask: PixelMask? = nil,
        cancelled: @Sendable () -> Bool = SpectroCancellation.task
    ) throws -> [PowerLawParameters?] {
        let setup = try prepare(coreLoss: coreLoss, edges: edges, options: options, mask: mask, lowLoss: nil)
        let e1 = setup.axis.energy(ofChannel: setup.start)
        let window = try PowerLawWindow(axis: setup.axis, from: e1, to: setup.firstOnset - options.preEdgeSafeWindowEV)
        let n = coreLoss.channels
        let counts = coreLoss.storedCounts
        var scratch = [Double](repeating: 0, count: max(n, 1))
        var out = [PowerLawParameters?](repeating: nil, count: coreLoss.pixelCount)
        try scratch.withUnsafeMutableBufferPointer { row in
            for p in 0 ..< coreLoss.pixelCount {
                if p % 4096 == 0 { try SpectroCancellation.check(cancelled) }
                if let mask, !mask[p] { continue }
                counts.copy(start: p * n, count: n, into: row.baseAddress!)
                if case .success(let f) = PowerLawFit.estimate(UnsafeBufferPointer(start: row.baseAddress!, count: n), window: window) {
                    out[p] = PowerLawParameters(a: f.a, r: f.r)
                }
            }
        }
        return out
    }

    // MARK: Per-edge windows

    private struct WindowedPixel: Sendable {
        var failure: EELSUnavailable?
        var backgrounds: [PowerLawParameters?] = []
        var intensities: [Double] = []
        var intensityStds: [Double?] = []
        var signalChi: [Float?] = []
        var backgroundChi: [Float?] = []
        var signalMisfit: [Bool?] = []
        var backgroundMisfit: [Bool?] = []
        var rss = 0.0
        var atBound = false
    }

    /// 1 sigma of a windowed edge intensity I = sum(c d) / sum(c^2), d = y - B, B = A E^-r s the fitted power law, under Poisson counts
    /// (v = max(y, 0)): Var(I) = [sum_signal c^2 v + g^T C g] / (sum c^2)^2, C the sandwich covariance (J^T J)^-1 J^T diag(v) J (J^T J)^-1 of the
    /// unweighted (A, r) fit over the background rows, g = sum_signal c dB/d(A, r). With r on a bound of the exponent range, or J^T J singular,
    /// r is held fixed (C is the variance of A alone). The error propagation behind Egerton's h factor. Each of the two fits' variances is multiplied by
    /// max(1, its own reduced chi-squared) (`signalChi`, `backgroundChi`). validation: "none".
    private static func intensityStd(
        work: [Double], bgRows: [Range<Int>], logE: [Double], signalRows: Range<Int>, column: [Double], cc: Double, a: Double, r: Double, atBound: Bool,
        energies: [Double], scale: Double, signalChi: Double, backgroundChi: Double
    ) -> (std: Double, covariance: (aa: Double, ar: Double, rr: Double)) {
        var signalNoise = 0.0
        var g0 = 0.0, g1 = 0.0
        for (i, k) in signalRows.enumerated() {
            let c = column[i]
            signalNoise += c * c * max(work[k], 0)
            let b = Libm.pow(energies[k], -r) * scale
            g0 += c * b; g1 += c * (-a * b * log(energies[k]))
        }
        var s00 = 0.0, s01 = 0.0, s11 = 0.0          // J^T J
        var m00 = 0.0, m01 = 0.0, m11 = 0.0          // J^T diag(v) J
        var n = 0          // index into the flattened background rows (`logE`)
        for rr in bgRows { for k in rr {
            let b = Libm.pow(energies[k], -r) * scale
            let j0 = b, j1 = -a * b * logE[n], v = max(work[k], 0)
            n += 1
            s00 += j0 * j0; s01 += j0 * j1; s11 += j1 * j1
            m00 += v * j0 * j0; m01 += v * j0 * j1; m11 += v * j1 * j1
        } }
        var backgroundVar = 0.0, covariance = (aa: 0.0, ar: 0.0, rr: 0.0)
        let det = s00 * s11 - s01 * s01
        if !atBound, det.isFinite, det > 1e-12 * s00 * s11, s00 > 0 {
            // C = S^-1 M S^-1 with S^-1 = [[s11, -s01], [-s01, s00]] / det
            let i00 = s11 / det, i01 = -s01 / det, i11 = s00 / det
            let t00 = i00 * m00 + i01 * m01, t01 = i00 * m01 + i01 * m11
            let t10 = i01 * m00 + i11 * m01, t11 = i01 * m01 + i11 * m11
            let c00 = t00 * i00 + t01 * i01, c01 = t00 * i01 + t01 * i11
            let c10 = t10 * i00 + t11 * i01, c11 = t10 * i01 + t11 * i11
            backgroundVar = g0 * (c00 * g0 + c01 * g1) + g1 * (c10 * g0 + c11 * g1)
            covariance = (c00, (c01 + c10) / 2, c11)
        } else if s00 > 0 {
            backgroundVar = g0 * g0 * m00 / (s00 * s00)
            covariance.aa = m00 / (s00 * s00)
        }
        return (max(0, (signalNoise * max(signalChi, 1) + backgroundVar * max(backgroundChi, 1)) / (cc * cc)).squareRoot(), covariance)
    }

    /// Pearson's chi-squared of `counts` against `model` over the degrees of freedom; channels with a model that is not positive are left out, and 1 comes back
    /// where nothing is left to judge by.
    private static func reducedChiSquared(counts: [Double], model: [Double], parameters: Int) -> Double {
        var chi = 0.0, n = 0
        for (y, m) in zip(counts, model) where m > 0 { chi += (y - m) * (y - m) / m; n += 1 }
        return n > parameters && chi.isFinite ? chi / Double(n - parameters) : 1
    }

    /// Whether a window's counts miss the model by more than noise explains (`ChiSquaredChance`), per channel or summed over 8 blocks of channels, which show
    /// a broad misfit that is small in every channel. `difference` is counts minus background, `expected` the model's counts. `columns` are what the
    /// difference may hold without being a misfit: first `free` columns of any amount, then columns whose amounts have an expected spread, given as the
    /// inverse of their covariance (`information`, row by row). For the signal window these are the edge, and the background's error in level and slope: the
    /// chi-squared at the best amounts is then that of a right model, extrapolated background included.
    private static func missesMoreThanNoise(difference: [Double], expected: [Double], columns: [[Double]], free: Int, information: [Double]) -> Bool {
        let n = difference.count, m = columns.count
        for groups in [n, 8] where groups == n || n >= 3 * groups {
            var normal = [Double](repeating: 0, count: m * m), right = [Double](repeating: 0, count: m), sums = [Double](repeating: 0, count: m)
            var chi = 0.0, variance = 0.0, used = 0
            for g in 0 ..< groups {
                var d = 0.0, e = 0.0
                for j in 0 ..< m { sums[j] = 0 }
                for i in g * n / groups ..< (g + 1) * n / groups where expected[i] > 0 {
                    d += difference[i]; e += expected[i]
                    for j in 0 ..< m { sums[j] += columns[j][i] }
                }
                guard e > 0 else { continue }
                used += 1; chi += d * d / e; variance += 2 + 1 / e
                for j in 0 ..< m { right[j] += sums[j] * d / e; for l in 0 ... j { normal[j * m + l] += sums[j] * sums[l] / e } }
            }
            let prior = m - free
            for j in 0 ..< prior { for l in 0 ... j { normal[(free + j) * m + free + l] += information[j * prior + l] } }
            // chi-squared at the best amounts: chi - |L^-1 right|^2, L the Cholesky factor of `normal`; a column with nothing of its own is left out.
            for j in 0 ..< m {
                let own = normal[j * m + j]
                for l in 0 ..< j { normal[j * m + j] -= normal[j * m + l] * normal[j * m + l]; right[j] -= normal[j * m + l] * right[l] }
                let pivot = normal[j * m + j] > 1e-12 * own ? normal[j * m + j].squareRoot() : 0
                normal[j * m + j] = pivot
                right[j] = pivot > 0 ? right[j] / pivot : 0
                for i in j + 1 ..< max(m, j + 1) {
                    for l in 0 ..< j { normal[i * m + j] -= normal[i * m + l] * normal[j * m + l] }
                    normal[i * m + j] = pivot > 0 ? normal[i * m + j] / pivot : 0
                }
                chi -= right[j] * right[j]
            }
            let k = Double(used - free)
            if k > 0, chi.isFinite, chi / k > ChiSquaredChance.limit(degreesOfFreedom: k, variance: variance * k / Double(used)) { return true }
        }
        return false
    }

    private static func fitWindowed(
        coreLoss: CoreLossSpectrumImage, edges: [CoreLossEdge], microscope: EELSMicroscope, lowLoss: LowLossSpectrumImage?, mask: PixelMask?,
        options: EELSModelOptions, windows: [EdgeWindows], cancelled: @Sendable () -> Bool, progress: (@Sendable (Double) -> Void)?
    ) throws -> EELSModelResult {
        // the same checks and the same twin grouping as `prepare`, without the one-range window
        guard !edges.isEmpty else { throw EELSModelError.noEdgeInRange(fromEV: coreLoss.energyOffsetEV, toEV: coreLoss.energyOffsetEV) }
        guard options.exponentRange.lowerBound.isFinite, options.exponentRange.upperBound.isFinite,
              options.exponentRange.lowerBound < options.exponentRange.upperBound else { throw EELSModelError.invalidExponentRange }
        if let mask, mask.count != coreLoss.pixelCount { throw EELSModelError.maskShapeMismatch(expected: coreLoss.pixelCount, got: mask.count) }
        if let ll = lowLoss, ll.pixelCount != coreLoss.pixelCount { throw EELSModelError.lowLossShapeMismatch(expected: coreLoss.pixelCount, got: ll.pixelCount) }
        let axis = try EELSAxis(offset: coreLoss.energyOffsetEV, scale: coreLoss.energyScaleEV, size: coreLoss.channels)
        var seen = Set<String>()
        var byKey: [String: [CoreLossEdge]] = [:]
        for e in edges {
            guard CoreLossEdge.bundled.contains(e) else { throw EELSModelError.edgeNotBundled(e.description) }
            guard seen.insert(e.element + " " + e.subshell).inserted else { throw EELSModelError.duplicateEdge(e.description) }
            byKey[e.element + " " + e.family, default: []].append(e)
        }
        var groups = byKey.values.map { shells -> Group in
            let sorted = shells.sorted { $0.subshell < $1.subshell }
            return Group(master: sorted.last!, shells: sorted)
        }
        groups.sort { ($0.master.onsetEV, $0.master.element) < ($1.master.onsetEV, $1.master.element) }
        let m = groups.count
        guard windows.count == m else { throw EELSModelError.edgeWindowCountMismatch(expected: m, got: windows.count) }

        // the channels of every window, checked
        var bgRowsV = [[Range<Int>]](), sigRowsV = [Range<Int>]()
        for g in 0 ..< m {
            let name = groups[g].master.element + " " + groups[g].master.family
            let w = windows[g]
            func check(_ r: ClosedRange<Double>, _ what: String, minChannels: Int) throws -> Range<Int> {
                guard r.lowerBound.isFinite, r.upperBound.isFinite else { throw EELSModelError.edgeWindowInvalid(edge: name, why: "\(what) window is not finite") }
                guard r.lowerBound >= axis.lowValue - 1e-9, r.upperBound <= axis.highValue + 1e-9 else {
                    throw EELSModelError.edgeWindowInvalid(edge: name, why: "\(what) window \(r.lowerBound) to \(r.upperBound) eV is not inside the axis \(axis.lowValue) to \(axis.highValue) eV")
                }
                let rows = EdgeWindows.rows(r, offset: axis.offset, scale: axis.scale, size: axis.size)
                guard rows.count >= minChannels else { throw EELSModelError.edgeWindowInvalid(edge: name, why: "\(what) window holds \(rows.count) channels, needs \(minChannels)") }
                guard axis.energy(ofChannel: rows.lowerBound) > 0 else { throw EELSModelError.edgeWindowInvalid(edge: name, why: "\(what) window is not at positive energy") }
                return rows
            }
            var bg = [try check(w.backgroundEV, "background", minChannels: 2)]
            if let second = w.secondBackgroundEV { bg.append(try check(second, "second background", minChannels: 2)) }
            guard bg.reduce(0, { $0 + $1.count }) >= 4 else { throw EELSModelError.edgeWindowInvalid(edge: name, why: "background windows hold fewer than 4 channels") }
            bgRowsV.append(bg)
            sigRowsV.append(try check(w.signalEV, "signal", minChannels: 2))
        }
        let bgRows = bgRowsV, sigRows = sigRowsV
        for a in 0 ..< m { for b in (a + 1) ..< max(m, a + 1) where sigRows[a].overlaps(sigRows[b]) {
            let n = { (g: Int) in groups[g].master.element + " " + groups[g].master.family }
            throw EELSModelError.overlappingSignalWindows(n(a), n(b))
        } }

        let basis = try EELSEdgeBasis(axis: axis, groups: groups.map(\.shells), microscope: microscope, lowLoss: lowLoss)
        let np = coreLoss.pixelCount, n = coreLoss.channels
        let slots = EELSSlots<WindowedPixel?>(count: np, initial: nil)
        let bgLogE = bgRows.map { rs in rs.flatMap { r in r.map { log(basis.energies[$0]) } } }
        let range = options.exponentRange
        let counts = coreLoss.storedCounts
        do {
            try EELSParallel.forEachPixel(count: np, cancelled: cancelled, progress: progress) { p in
                if let mask, !mask[p] { slots.set(p, WindowedPixel(failure: .masked)); return }
                var out = WindowedPixel()
                var work = counts.row(start: p * n, count: n)                          // the spectrum with the edges fitted so far stripped
                for g in 0 ..< m {
                    var yb = [Double]()
                    for r in bgRows[g] { yb += r.map { work[$0] } }
                    let f = solve(y: yb, logE: bgLogE[g], scale: basis.scale, edgeColumns: [], range: range)
                    if f.failure != nil { slots.set(p, WindowedPixel(failure: .fitFailed)); return }
                    out.backgrounds.append(PowerLawParameters(a: f.a, r: f.r)); out.atBound = out.atBound || f.atBound
                    let rows = sigRows[g]
                    let column = basis.column(group: g, pixel: p, rows: rows)
                    var cc = 0.0, cd = 0.0
                    var d = [Double](repeating: 0, count: rows.count)
                    for (i, k) in rows.enumerated() {
                        d[i] = work[k] - f.a * Libm.pow(basis.energies[k], -f.r) * basis.scale
                        cc += column[i] * column[i]; cd += column[i] * d[i]
                    }
                    guard cc > 0 else { slots.set(p, WindowedPixel(failure: .fitFailed)); return }   // the window lies below the edge's onset
                    let intensity = max(0, cd / cc)
                    out.intensities.append(intensity)
                    if options.stripPrecedingEdges && g > 0 {
                        out.intensityStds.append(nil); out.signalChi.append(nil); out.backgroundChi.append(nil)
                        out.signalMisfit.append(nil); out.backgroundMisfit.append(nil)
                    } else {
                        let backgroundRows = bgRows[g].flatMap { Array($0) }
                        let below = backgroundRows.map { f.a * Libm.pow(basis.energies[$0], -f.r) * basis.scale }
                        let above = rows.map { f.a * Libm.pow(basis.energies[$0], -f.r) * basis.scale }
                        let expected = above.enumerated().map { $1 + cd / cc * column[$0] }
                        let backgroundChi = reducedChiSquared(counts: yb, model: below, parameters: f.atBound ? 1 : 2)
                        let signalChi = reducedChiSquared(counts: rows.map { work[$0] }, model: expected, parameters: 1)
                        let (std, c) = intensityStd(
                            work: work, bgRows: bgRows[g], logE: bgLogE[g], signalRows: rows, column: column, cc: cc, a: f.a, r: f.r, atBound: f.atBound,
                            energies: basis.energies, scale: basis.scale, signalChi: signalChi, backgroundChi: backgroundChi)
                        out.intensityStds.append(std); out.signalChi.append(Float(signalChi)); out.backgroundChi.append(Float(backgroundChi))
                        // The background as level (ln B at the window's middle) and slope, which are nearly independent there.
                        let middle = bgLogE[g].reduce(0, +) / Double(max(bgLogE[g].count, 1))
                        let slope = { (model: [Double], channels: [Int]) in zip(model, channels).map { -$0 * (log(basis.energies[$1]) - middle) } }
                        let belowColumns = f.a > 0 ? (c.rr > 0 ? [below, slope(below, backgroundRows)] : [below]) : []
                        out.backgroundMisfit.append(missesMoreThanNoise(
                            difference: zip(yb, below).map { $0 - $1 }, expected: below, columns: belowColumns, free: belowColumns.count, information: []))
                        var columns = [column], information: [Double] = []
                        if f.a > 0, c.aa > 0 {
                            let level = c.aa / (f.a * f.a) - 2 * middle * c.ar / f.a + middle * middle * c.rr, both = c.ar / f.a - middle * c.rr
                            let det = level * c.rr - both * both
                            if c.rr > 0, det > 0 {
                                columns += [above, slope(above, Array(rows))]
                                information = [c.rr / det, -both / det, -both / det, level / det]
                            } else if c.rr == 0 {
                                columns.append(above); information = [1 / level]
                            }
                        }
                        out.signalMisfit.append(missesMoreThanNoise(difference: d, expected: expected, columns: columns, free: 1, information: information))
                    }
                    for i in 0 ..< rows.count { let e = d[i] - intensity * column[i]; out.rss += e * e }
                    if options.stripPrecedingEdges, g + 1 < m, intensity > 0 {        // strip this edge, tail included, before the next one is fitted
                        let full = basis.column(group: g, pixel: p, rows: 0 ..< n)
                        for k in 0 ..< n { work[k] -= intensity * full[k] }
                    }
                }
                slots.set(p, out)
            }
        }
        var pixels: [[EdgeIntensityPixel]] = [], backgrounds: [PowerLawParameters?] = [], perEdge: [[PowerLawParameters?]] = []
        var atBound: [Bool] = [], rss: [Double?] = []
        for p in 0 ..< np {
            let f = slots[p]!
            if let why = f.failure {
                pixels.append([EdgeIntensityPixel](repeating: EdgeIntensityPixel(intensity: nil, arealDensityPerNM2: nil, unavailable: why), count: m))
                backgrounds.append(nil); perEdge.append([PowerLawParameters?](repeating: nil, count: m)); atBound.append(false); rss.append(nil)
                continue
            }
            pixels.append((0 ..< m).map { g in
                EdgeIntensityPixel(intensity: f.intensities[g], arealDensityPerNM2: basis.convolved ? f.intensities[g] * 1e10 : nil, unavailable: nil, intensityStd: f.intensityStds[g],
                                   signalChi2: f.signalChi[g], backgroundChi2: f.backgroundChi[g],
                                   signalMisfit: f.signalMisfit[g], backgroundMisfit: f.backgroundMisfit[g])
            })
            backgrounds.append(f.backgrounds[0]); perEdge.append(f.backgrounds); atBound.append(f.atBound); rss.append(f.rss)
        }
        let lo = bgRows.flatMap { $0 }.map(\.lowerBound).min()!, hi = sigRows.map(\.upperBound).max()!
        var result = EELSModelResult(
            nx: coreLoss.nx, ny: coreLoss.ny, edges: groups.map(\.master), shells: groups.map(\.shells), pixels: pixels,
            backgrounds: backgrounds, exponentAtBound: atBound, residualSumOfSquares: rss,
            windowEV: axis.energy(ofChannel: lo) ... axis.energy(ofChannel: hi - 1),
            preEdgeWindowEV: axis.energy(ofChannel: bgRows[0][0].lowerBound) ... axis.energy(ofChannel: bgRows[0][0].upperBound - 1),
            convolved: basis.convolved, methodName: methodName + "; per-edge windows (sequence: power law on each background window, then the edge on its signal window" + (options.stripPrecedingEdges ? ", then the edge stripped from the spectrum)" : ")"),
            validation: "none", basis: basis)
        result.edgeWindows = windows
        result.fitRangeEV = sigRows.map { axis.energy(ofChannel: $0.lowerBound) ... axis.energy(ofChannel: $0.upperBound - 1) }
        result.edgeBackgrounds = perEdge
        result.strippedPrecedingEdges = options.stripPrecedingEdges
        result.exponentRange = range
        result.signalRows = sigRows
        return result
    }

    // MARK: Setup

    struct Group { var master: CoreLossEdge; var shells: [CoreLossEdge] }

    struct Setup {
        let axis: EELSAxis
        let groups: [Group]
        let start: Int
        let preEdgeEnd: Int
        let firstOnset: Double
    }

    static func prepare(coreLoss: CoreLossSpectrumImage, edges: [CoreLossEdge], options: EELSModelOptions, mask: PixelMask?,
                        lowLoss: LowLossSpectrumImage?) throws -> Setup {
        guard !edges.isEmpty else { throw EELSModelError.noEdgeInRange(fromEV: coreLoss.energyOffsetEV, toEV: coreLoss.energyOffsetEV) }
        guard options.preEdgeSafeWindowEV.isFinite, options.preEdgeSafeWindowEV >= 0 else { throw EELSModelError.invalidExponentRange }
        guard options.exponentRange.lowerBound.isFinite, options.exponentRange.upperBound.isFinite,
              options.exponentRange.lowerBound < options.exponentRange.upperBound else { throw EELSModelError.invalidExponentRange }
        if let mask, mask.count != coreLoss.pixelCount { throw EELSModelError.maskShapeMismatch(expected: coreLoss.pixelCount, got: mask.count) }
        if let ll = lowLoss, ll.pixelCount != coreLoss.pixelCount {
            throw EELSModelError.lowLossShapeMismatch(expected: coreLoss.pixelCount, got: ll.pixelCount)
        }
        let axis = try EELSAxis(offset: coreLoss.energyOffsetEV, scale: coreLoss.energyScaleEV, size: coreLoss.channels)
        var seen = Set<String>()
        var byKey: [String: [CoreLossEdge]] = [:]
        for e in edges {
            guard CoreLossEdge.bundled.contains(e) else { throw EELSModelError.edgeNotBundled(e.description) }
            guard seen.insert(e.element + " " + e.subshell).inserted else { throw EELSModelError.duplicateEdge(e.description) }
            byKey[e.element + " " + e.family, default: []].append(e)
        }
        var groups = byKey.values.map { shells -> Group in
            let sorted = shells.sorted { $0.subshell < $1.subshell }
            return Group(master: sorted.last!, shells: sorted)
        }
        groups.sort { ($0.master.onsetEV, $0.master.element) < ($1.master.onsetEV, $1.master.element) }
        // start: exSpy's `_get_start_energy`: below the axis start (or nil) is the axis start.
        var start = 0
        if let s = options.startEnergyEV, s > axis.lowValue {
            guard s.isFinite, s <= axis.highValue else { throw EELSModelError.noEdgeInRange(fromEV: s, toEV: axis.highValue) }
            start = try axis.valueRangeToIndices(s, axis.highValue).first
        }
        let startEV = axis.energy(ofChannel: start)
        // every shell must have its onset inside the fit range (exSpy turns one below the first channel into background; refused here)
        let all = groups.flatMap(\.shells)
        for shell in all where !(shell.onsetEV > startEV && shell.onsetEV <= axis.highValue) {
            throw EELSModelError.noEdgeInRange(fromEV: startEV, toEV: axis.highValue)
        }
        let firstOnset = all.map(\.onsetEV).min()!
        let (i1, i2) = try axis.valueRangeToIndices(startEV, firstOnset - options.preEdgeSafeWindowEV)
        guard i2 - i1 >= 4 else { throw EELSModelError.preEdgeWindowTooNarrow(channels: i2 - i1) }
        guard axis.energy(ofChannel: i1) > 0 else { throw EELSEdgeError.backgroundWindowNotPositive(fromEV: axis.energy(ofChannel: i1)) }
        return Setup(axis: axis, groups: groups, start: i1, preEdgeEnd: i2, firstOnset: firstOnset)
    }

    // MARK: The per-pixel solve

    struct PixelFit: Sendable {
        var failure: EELSUnavailable?
        var a = 0.0, r = 0.0, rss = 0.0
        var intensities: [Double] = []
        var atBound = false
        init(failure: EELSUnavailable) { self.failure = failure }
        init(a: Double, r: Double, rss: Double, intensities: [Double], atBound: Bool) {
            failure = nil; self.a = a; self.r = r; self.rss = rss; self.intensities = intensities; self.atBound = atBound
        }
    }

    /// min over r in `range`, A >= 0 and intensities >= 0 of |y - A E^-r scale - sum I_g column_g|^2 (variable projection).
    static func solve(y: [Double], logE: [Double], scale: Double, edgeColumns: [[Double]], range: ClosedRange<Double>) -> PixelFit {
        let w = y.count, m = edgeColumns.count
        var matrix = ColumnMatrix(rows: w, cols: m + 1)
        for g in 0 ..< m { for i in 0 ..< w { matrix.data[(g + 1) * w + i] = edgeColumns[g][i] } }
        var best: (rss: Double, coefficients: [Double], r: Double)?
        func profile(_ r: Double) -> Double {
            for i in 0 ..< w { matrix.data[i] = exp(-r * logE[i]) * scale }
            let solution = LeastSquaresFit.solve(nonNegative: matrix, y: y)
            guard solution.converged else { return .infinity }
            var sum = 0.0
            for i in 0 ..< w {
                var model = 0.0
                for j in 0 ... m { model += matrix.data[j * w + i] * solution.nonNegative[j] }
                let d = y[i] - model
                sum += d * d
            }
            guard sum.isFinite else { return .infinity }
            if best == nil || sum < best!.rss { best = (sum, solution.nonNegative, r) }
            return sum
        }
        // A coarse grid finds the basin; Brent's method then polishes the minimum inside the neighbouring grid points.
        let cells = 20
        let lo = range.lowerBound, hi = range.upperBound
        let step = (hi - lo) / Double(cells)
        var values = [Double](repeating: .infinity, count: cells + 1)
        for i in 0 ... cells { values[i] = profile(lo + step * Double(i)) }
        guard let gi = values.indices.min(by: { values[$0] < values[$1] }), values[gi].isFinite else { return PixelFit(failure: .fitFailed) }
        var a = lo + step * Double(max(gi - 1, 0)), c = lo + step * Double(min(gi + 1, cells))
        let r = lo + step * Double(gi)
        if c > a {
            // Brent (Numerical Recipes `brent`), golden-section with parabolic steps, on [a, c] starting from the grid minimum.
            let golden = 0.3819660112501051
            var x = r, w2 = r, v = r
            var fx = values[gi], fw = fx, fv = fx
            var d = 0.0, e = 0.0
            for _ in 0 ..< 100 {
                let xm = 0.5 * (a + c)
                let tol1 = 1e-10 * abs(x) + 1e-12, tol2 = 2 * tol1
                if abs(x - xm) <= tol2 - 0.5 * (c - a) { break }
                var useGolden = true
                if abs(e) > tol1 {
                    let r1 = (x - w2) * (fx - fv), q0 = (x - v) * (fx - fw)
                    var p = (x - v) * q0 - (x - w2) * r1
                    var q = 2 * (q0 - r1)
                    if q > 0 { p = -p }
                    q = abs(q)
                    let etemp = e
                    e = d
                    if !(abs(p) >= abs(0.5 * q * etemp) || p <= q * (a - x) || p >= q * (c - x)) {
                        d = p / q
                        let u = x + d
                        if u - a < tol2 || c - u < tol2 { d = xm >= x ? tol1 : -tol1 }
                        useGolden = false
                    }
                }
                if useGolden {
                    e = x >= xm ? a - x : c - x
                    d = golden * e
                }
                let u = abs(d) >= tol1 ? x + d : x + (d >= 0 ? tol1 : -tol1)
                let fu = profile(u)
                if fu <= fx {
                    if u >= x { a = x } else { c = x }
                    v = w2; fv = fw; w2 = x; fw = fx; x = u; fx = fu
                } else {
                    if u < x { a = u } else { c = u }
                    if fu <= fw || w2 == x { v = w2; fv = fw; w2 = u; fw = fu }
                    else if fu <= fv || v == x || v == w2 { v = u; fv = fu }
                }
            }
        }
        // the best evaluation seen is the answer (the grid or a Brent point, whichever fit better)
        guard let result = best else { return PixelFit(failure: .fitFailed) }
        return PixelFit(a: result.coefficients[0], r: result.r, rss: result.rss, intensities: Array(result.coefficients.dropFirst()),
                        atBound: endsOnBound(result.r, of: range))
    }

    /// Whether a fitted exponent lies on a bound of the range it was searched in.
    static func endsOnBound(_ r: Double, of range: ClosedRange<Double>) -> Bool {
        [range.lowerBound, range.upperBound].contains { abs(r - $0) < 1e-6 * max(1, abs($0)) + 1e-9 }
    }
}
