//
//  EELSThickness.swift
//  Role: The t/λ thickness map of a low-loss spectrum image by the
//        log-ratio method, a port of exSpy 7185a4d1's `estimate_thickness` (`exspy/signals/_eels.py:755-868`) with its
//        threshold (`:641-753`) and zero-loss sum (`:566-639`).
//

import Foundation
import SpectroCore

public nonisolated enum EELSThickness {

    /// The method named in every result.
    public static let methodName = "log-ratio, exSpy 7185a4d1"

    /// t/λ = ln(I_t / I_0) per pixel, with I_t the sum over every channel and I_0 the zero-loss sum from `threshold` (or the sum of
    /// `zeroLoss`); optionally the absolute thickness from a mean free path.
    ///
    /// - Parameters:
    ///   - image: the low-loss spectrum image; the zero-loss peak at 0 eV, counts per channel (see `LowLossSpectrumImage`).
    ///   - threshold: how I_0 is cut (`ThresholdRule`). Ignored when `zeroLoss` is given (exSpy: `zlp` takes precedence, `_eels.py:810-813`).
    ///   - zeroLoss: a zero-loss spectrum image with the same `nx`, `ny` (any channel count: only its sum per pixel is used, so its counts
    ///     must be on the same scale as `image`'s). I_0 is that sum.
    ///   - meanFreePath: the λ source for `thicknessNM`; nil gives t/λ only.
    ///   - darkLevel: what the detector adds to every channel of every pixel, in stored counts a channel, taken off as each spectrum is read
    ///     (exSpy: `estimate_thickness` on `s - level`; the image itself stays as it is). A level left in counts into I_t channel by channel and
    ///     reads as thickness. It comes off before the estimated rule looks for its threshold, too. The error of t/λ takes a level above 0 as
    ///     counted (dark current), see `ThicknessPixel.sigmaCounting`. Not with `zeroLoss`: that image has a level of its own, so take both off before.
    ///   - cancelled: asked once per block of pixels; true throws `SpectroCancelled` and nothing is kept.
    ///   - progress: fraction 0...1, monotone, ends at 1.
    /// - Throws: `EELSThicknessError` for inputs the method cannot start from; a pixel it cannot answer is a nil with a reason, not a throw.
    public static func logRatio(
        _ image: LowLossSpectrumImage,
        threshold: ThresholdRule = .estimated(),
        zeroLoss: LowLossSpectrumImage? = nil,
        meanFreePath: MeanFreePathSource? = nil,
        darkLevel: Double = 0,
        cancelled: @Sendable () -> Bool = SpectroCancellation.task,
        progress: (@Sendable (Double) -> Void)? = nil
    ) throws -> ThicknessMap {
        let nx = image.nx, ny = image.ny, nch = image.channels, np = image.pixelCount
        if let z = zeroLoss, z.nx != nx || z.ny != ny {
            throw EELSThicknessError.zeroLossShapeMismatch(expectedNx: nx, expectedNy: ny, gotNx: z.nx, gotNy: z.ny)
        }
        guard (darkLevel * Double(nch)).isFinite else { throw EELSThicknessError.invalidDarkLevel("it is not a finite number, or too large to add up") }
        guard darkLevel == 0 || zeroLoss == nil else {
            throw EELSThicknessError.invalidDarkLevel("I_0 comes from a separate zero-loss image, which has a dark level of its own")
        }
        let lambda = try meanFreePath.map { try InelasticMeanFreePath.resolve($0) }
        let axis = try EELSAxis(offset: image.energyOffsetEV, scale: image.energyScaleEV, size: nch)

        // The route to I_0, validated before any pixel is touched.
        enum Route {
            case zeroLossSpectrum
            case fixed(energy: Double, stop: Int)
            case perPixel(energies: [Double], unavailableForNaN: ThicknessUnavailable)
        }
        var route: Route
        var estimatedTolerance: Double?
        var progressBase = 0.0                           // the threshold search, when there is one, takes the first half of the progress
        var zeroLossSource: ZeroLossSource
        if zeroLoss != nil {
            route = .zeroLossSpectrum; zeroLossSource = .zeroLossSpectrum
        } else {
            zeroLossSource = .threshold(threshold)
            switch threshold {
            case .fixed(let theta):
                route = .fixed(energy: theta, stop: try axis.zeroLossStop(forFixedThreshold: theta))
            case .perPixel(let thetas):
                guard thetas.count == np else { throw EELSThicknessError.perPixelThresholdCount(expected: np, got: thetas.count) }
                route = .perPixel(energies: thetas, unavailableForNaN: .thresholdNotANumber)
            case .estimated(let window, let start, let windowLength, let polynomialOrder, let tolerance):
                let found = try ElasticThreshold.estimate(
                    stored: image.storedCounts, pixelCount: np, navigationWidth: image.nx, channels: nch, axis: axis, window: window,
                    start: start, windowLength: windowLength, polynomialOrder: polynomialOrder, tolerance: tolerance,
                    darkLevel: darkLevel, cancelled: cancelled, progress: progress.map { p in { @Sendable f in p(0.5 * f) } })
                estimatedTolerance = found.tolerance
                progressBase = 0.5
                route = .perPixel(energies: found.thresholdEV, unavailableForNaN: .noInflexionFound)
            }
        }

        var pixels = [ThicknessPixel]()
        pixels.reserveCapacity(np)
        let correction = lambda?.correction
        let lambdaNM = lambda?.lambdaNM
        let block = 2048
        // One pixel's spectrum at a time, as Doubles (a float32 cube is widened a row at a time, never as a whole: SpectroKit#94).
        var scratch = [Double](repeating: 0, count: nch)
        let counts = image.storedCounts
        // The zero-loss spectrum image, when given, is read a pixel at a time the same way (SpectroKit#97).
        var zeroScratch = [Double](repeating: 0, count: max(zeroLoss?.channels ?? 0, 1))
        try scratch.withUnsafeMutableBufferPointer { rowBuffer in
            try zeroScratch.withUnsafeMutableBufferPointer { zbuf in
                for p in 0..<np {
                    if p % block == 0 {
                        try SpectroCancellation.check(cancelled)
                        progress?(progressBase + (1 - progressBase) * Double(p) / Double(np))
                    }
                    counts.copy(start: p * nch, count: nch, into: rowBuffer.baseAddress!)
                    if darkLevel != 0 { for c in 0..<nch { rowBuffer[c] -= darkLevel } }
                    let row = UnsafePointer(rowBuffer.baseAddress!)
                    let iTotal = NumpySum.pairwise(row, count: nch)
                    var centre = 0
                    var best = row[0]
                    for c in 1..<nch where row[c] > best { best = row[c]; centre = c }
                    let zlpCentre = axis.energy(ofChannel: centre)

                    var i0: Double?
                    var thetaEV: Double?
                    var thetaChannel: Int?
                    var missing: ThicknessUnavailable?
                    switch route {
                    case .zeroLossSpectrum:
                        zeroLoss!.storedCounts.copy(start: p * zeroLoss!.channels, count: zeroLoss!.channels, into: zbuf.baseAddress!)
                        i0 = NumpySum.pairwise(zbuf.baseAddress!, count: zeroLoss!.channels)
                    case .fixed(let energy, let stop):
                        thetaEV = energy; thetaChannel = stop
                        i0 = NumpySum.pairwise(row, count: stop)
                    case .perPixel(let energies, let nanReason):
                        let theta = energies[p]
                        if theta.isNaN {
                            missing = nanReason
                        } else if let ind = axis.channel(ofEnergy: theta) {
                            thetaEV = theta; thetaChannel = ind
                            i0 = NumpySum.pairwise(row, count: ind)
                        } else {
                            thetaEV = theta
                            missing = .thresholdOutsideAxis
                        }
                    }

                    var t: Double?, sigma: Double?, sigmaWhy: SigmaUnavailable?, thickness: Double?
                    if missing == nil, let i0v = i0 {
                        if !(i0v > 0) {
                            missing = .zeroLossIntensityNotPositive
                        } else if !(iTotal > 0) {
                            missing = .totalIntensityNotPositive
                        } else {
                            let ratio = log(iTotal / i0v)
                            t = ratio
                            if case .zeroLossSpectrum = route {
                                sigmaWhy = .zeroLossFromSeparateSpectrum
                            } else {
                                sigma = countingSigma(i0: i0v, iTotal: iTotal, darkLevel: darkLevel, below: thetaChannel ?? 0, channels: nch)
                                if sigma == nil { sigmaWhy = .totalBelowZeroLoss }
                            }
                            if let lambdaNM {
                                // exSpy: t_over_lambda *= correction (with a density), then s.data *= mean_free_path (:828, :850).
                                let corrected = correction.map { ratio * $0 } ?? ratio
                                thickness = corrected * lambdaNM
                            }
                        }
                    }
                    pixels.append(ThicknessPixel(
                        tOverLambda: t, sigmaCounting: sigma, i0: i0, iTotal: iTotal, thresholdEV: thetaEV,
                        thresholdChannel: thetaChannel, zlpCentreEV: zlpCentre, thicknessNM: thickness,
                        unavailable: missing, sigmaUnavailable: sigmaWhy))
                }
            }
        }
        progress?(1)
        return ThicknessMap(nx: nx, ny: ny, pixels: pixels, method: methodName, zeroLoss: zeroLossSource,
                            meanFreePath: meanFreePath, meanFreePathNM: lambdaNM, angularCorrection: correction,
                            estimatedTolerance: estimatedTolerance, darkLevel: darkLevel, validation: "none")
    }

    /// The counting error of t/λ = ln(X / Y), X = `iTotal` and Y = `i0` after the level, both above 0. The counts that scatter are the recorded ones,
    /// level included: A below the threshold (part of both sums) and B above it (part of X alone), so Var = A (1/X - 1/Y)² + B / X². Without a level
    /// A = Y and B = X - Y, and that is 1/Y - 1/X. A level below 0 puts back what a dark reference took too much: the stored counts are then fewer than
    /// were counted, so A = Y and B = X - Y stand again. nil where B is negative: no counts are. On a level X < Y is
    /// no reason for nil: the noise does that in half of the places without a specimen.
    private static func countingSigma(i0: Double, iTotal: Double, darkLevel: Double, below: Int, channels: Int) -> Double? {
        guard darkLevel > 0 else { return iTotal >= i0 ? (1 / i0 - 1 / iTotal).squareRoot() : nil }
        let recordedBelow = i0 + darkLevel * Double(below)
        let recordedAbove = (iTotal - i0) + darkLevel * Double(channels - below)
        guard recordedAbove >= 0 else { return nil }
        let both = 1 / iTotal - 1 / i0
        return (recordedBelow * both * both + recordedAbove / (iTotal * iTotal)).squareRoot()
    }
}
