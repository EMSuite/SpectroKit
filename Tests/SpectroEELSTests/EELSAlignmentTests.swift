//
//  EELSAlignmentTests.swift
//  Role: Refusals and shapes for every error case, rules derived by
//        hand (linear shifts of a ramp are exact, the crop indices, the mask width, floor and ceil value2index), and the planted truth
//        (the planted zero-loss shifts are recovered). The pins against exSpy are SpectroKitParityTests/AlignPinsTests.
//

import Foundation
import Testing
import SpectroTestSupport
import SpectroEELS
import SpectroCore

struct EELSAlignmentTests {

    private func ramp(pixels: Int = 2, channels: Int = 20, offset: Double = 0, scale: Double = 1) throws -> LowLossSpectrumImage {
        // value = 3 + 2 * channel + pixel: linear in the channel, so a linear shift is exact (also its linear extrapolation)
        var counts = [Double]()
        for p in 0..<pixels { for c in 0..<channels { counts.append(3 + 2 * Double(c) + Double(p)) } }
        return try LowLossSpectrumImage(nx: pixels, ny: 1, channels: channels, counts: counts, energyOffsetEV: offset, energyScaleEV: scale)
    }

    // MARK: shift

    /// Linear interpolation at `axis - shift` of a linear signal is the line itself: value(x - s) = 3 + 2 (c - s/scale), extrapolation included.
    @Test func testShiftOfARampIsExactAndLinearlyExtrapolated() throws {
        let image = try ramp(pixels: 1, channels: 20, offset: 10, scale: 0.5)
        let (out, kept) = try EELSAlignment.shift(image, byEV: [0.75], crop: false)
        #expect(kept == 0..<20)
        for c in 0..<20 { #expect(isEqual(out.counts[c], 3 + 2 * (Double(c) - 1.5), accuracy: 1e-12), "channel \(c)") }
    }

    /// A positive shift of 1.6 channels (0.8 eV at 0.5): ilow = ceil(offset + 0.8 -> channel 1.6) = 2; ihigh stays 20; a negative one cuts the top.
    @Test func testCropKeepsTheChannelsEveryShiftLeavesDefined() throws {
        let image = try ramp(pixels: 3, channels: 20, offset: 10, scale: 0.5)
        let up = try EELSAlignment.shift(image, byEV: [0, 0.8, 0.1], crop: true)
        #expect(up.keptChannels == 2..<20)
        #expect(up.image.channels == 18)
        #expect(isEqual(up.image.energyOffsetEV, 11.0, accuracy: 1e-12))
        let down = try EELSAlignment.shift(image, byEV: [0, -0.8, 0.1], crop: true)
        // high value 19.5, minus 0.8 -> 18.7: floor((18.7 - 10) / 0.5) = 17, ihigh = 18; the 0.1 eV positive shift gives ilow = ceil(0.2) = 1
        #expect(down.keptChannels == 1..<18)
        // zero and nil shifts leave a pixel alone
        let same = try EELSAlignment.shift(image, byEV: [nil, 0, nil], crop: true)
        #expect(same.image.counts == image.counts)
        #expect(same.keptChannels == 0..<20)
    }

    @Test func testShiftRefusals() throws {
        let image = try ramp()
        #expect(throws: EELSAlignmentError.shiftCountMismatch(expected: 2, got: 3)) { try EELSAlignment.shift(image, byEV: [0, 0, 0]) }
        #expect(throws: EELSAlignmentError.nonFiniteShift(pixel: 1)) { try EELSAlignment.shift(image, byEV: [0, .infinity]) }
        // a shift larger than the axis leaves nothing
        #expect(throws: EELSAlignmentError.emptyAfterCrop) { try EELSAlignment.shift(image, byEV: [30, 0], crop: true) }
    }

    // MARK: axis rounding

    @Test func testValue2IndexFloorAndCeilTruncateAtOneEMinusTwelveChannels() throws {
        let axis = try EELSAxis(offset: 5.0, scale: 0.5, size: 40)
        #expect(axis.channel(ofEnergy: 6.6, rounding: .up) == 4)        // 3.2 channels -> 4
        #expect(axis.channel(ofEnergy: 6.6, rounding: .down) == 3)
        #expect(axis.channel(ofEnergy: 6.5, rounding: .up) == 3)        // exactly 3 -> 3, not 4
        #expect(axis.channel(ofEnergy: 6.5 + 1e-13, rounding: .up) == 3, "below the 1e-12-channel truncation, a tie stays a tie")
        #expect(axis.channel(ofEnergy: 4.9, rounding: .up) == 0, "ceil(-0.2) is -0, which HyperSpy takes as channel 0")
        #expect(axis.channel(ofEnergy: 4.4, rounding: .up) == nil, "ceil(-1.2) is -1: below the axis HyperSpy raises")
        #expect(axis.channel(ofEnergy: 25.0, rounding: .down) == nil)
        #expect(axis.channel(ofEnergy: .nan, rounding: .up) == nil)
    }

    // MARK: centre and mask

    @Test func testCentreIsTheFirstMaximumAndMaskedPixelsAreNil() throws {
        // two equal maxima: the first wins (NumPy argmax); pixel 1 is masked
        let counts: [Double] = [1, 5, 5, 2,   9, 9, 9, 9,   0, 0, 7, 0]
        let image = try LowLossSpectrumImage(nx: 3, ny: 1, channels: 4, counts: counts, energyOffsetEV: -1, energyScaleEV: 0.5)
        let centres = try EELSAlignment.zeroLossPeakCentre(image, mask: [false, true, false])
        #expect(centres[0] == -0.5)
        #expect(centres[1] == nil)
        #expect(centres[2] == 0.0)
        #expect(throws: EELSAlignmentError.maskShapeMismatch(expected: 3, got: 2)) { try EELSAlignment.zeroLossPeakCentre(image, mask: [false, true]) }
    }

    @Test func testSignalRangeRestrictsTheSearch() throws {
        // a spike larger than the peak at -1.0 eV; searching (-0.5, 1.0) finds the real peak at 0.5
        let counts: [Double] = [50, 1, 1, 9, 2, 1]
        let image = try LowLossSpectrumImage(nx: 1, ny: 1, channels: 6, counts: counts, energyOffsetEV: -1, energyScaleEV: 0.5)
        #expect(try EELSAlignment.zeroLossPeakCentre(image)[0] == -1.0)
        #expect(try EELSAlignment.zeroLossPeakCentre(image, signalRangeEV: -0.5...1.0)[0] == 0.5)
        #expect(throws: EELSAlignmentError.self) { try EELSAlignment.zeroLossPeakCentre(image, signalRangeEV: 9...10) }
    }

    /// width 2 around the mean centre: the channels with |e - mean| <= 1 are true, edges included; the signal mask is OR-ed.
    @Test func testZeroLossPeakMaskWidthAndSignalMask() throws {
        let counts: [Double] = [0, 0, 0, 9, 0, 0, 0, 0, 0, 0]        // centre at channel 3 -> 1.0 eV (offset -0.5, scale 0.5)
        let image = try LowLossSpectrumImage(nx: 1, ny: 1, channels: 10, counts: counts, energyOffsetEV: -0.5, energyScaleEV: 0.5)
        let mask = try EELSAlignment.zeroLossPeakMask(image, widthEV: 2.0)
        #expect(mask == [false, true, true, true, true, true, false, false, false, false], "0 <= e <= 2 eV: channels at 0, 0.5, 1, 1.5 and 2.0")
        var signal = [Bool](repeating: false, count: 10); signal[9] = true
        #expect(try EELSAlignment.zeroLossPeakMask(image, widthEV: 2.0, signalMask: signal)[9])
        #expect(throws: EELSAlignmentError.maskShapeMismatch(expected: 10, got: 3)) { try EELSAlignment.zeroLossPeakMask(image, signalMask: [true, false, true]) }
    }

    // MARK: alignment

    @Test func testAlignmentRefusals() throws {
        let image = try Eels16.lowLoss()
        #expect(throws: EELSAlignmentError.maskShapeMismatch(expected: 12, got: 5)) { try EELSAlignment.alignZeroLossPeak(image, mask: [Bool](repeating: false, count: 5)) }
        let wrong = try CoreLossSpectrumImage(nx: 2, ny: 2, channels: 10, counts: [Double](repeating: 1, count: 40), energyOffsetEV: 100, energyScaleEV: 0.5)
        #expect(throws: EELSAlignmentError.alsoAlignShapeMismatch(index: 0)) { try EELSAlignment.alignZeroLossPeak(image, alsoAlign: [wrong]) }
        #expect(throws: EELSAlignmentError.self) { try EELSAlignment.alignZeroLossPeak(image, options: ZeroLossAlignmentOptions(interpolationPoints: -1)) }
        #expect(throws: EELSAlignmentError.signalRangeOutsideAxis(fromEV: 200, toEV: 210)) {
            try EELSAlignment.alignZeroLossPeak(image, options: ZeroLossAlignmentOptions(signalRangeEV: 200...210))
        }
    }

    @Test func testAnAllMaskedImageIsReturnedUnchanged() throws {
        let image = try Eels16.lowLoss()
        let result = try EELSAlignment.alignZeroLossPeak(image, mask: [Bool](repeating: true, count: 12))
        #expect(result.aligned.counts == image.counts)
        #expect(result.shiftEV.allSatisfy { $0 == nil })
        #expect(result.keptChannels == 0..<600)
    }

    /// PLANTED TRUTH (tools/eels-chain/pins.py: the ZLP of pixel p is planted at CENTRES[p], none on a channel): after alignment every pixel's
    /// zero-loss peak is at the same place within a tenth of a channel (subpixel: the cross-correlation refines to 1/6 channel), the total shift
    /// differences recover the planted centre differences within a quarter channel (0.025 eV: the correlation is quantised to 1/(points + 1) channel and linear upsampling biases a Gaussian's peak; the pins show the port reproduces exSpy's own shifts to 1e-9 eV, so this is exSpy's accuracy on this set; the coarse step alone is within half a channel, 0.05 eV), and with `calibrate` the common peak sits within a channel of 0 eV.
    @Test func testPlantedShiftsAreRecovered() throws {
        let image = try Eels16.lowLoss()
        let truth = Eels16.flat(Eels16.dict("zlp", "truth")["zlpCentreEV"])
        let result = try EELSAlignment.alignZeroLossPeak(image)
        let shifts = result.shiftEV.map { $0! }
        for p in 1..<12 {
            let planted = truth[0] - truth[p]
            #expect(abs((shifts[p] - shifts[0]) - planted) <= 0.025, "pixel \(p): shift difference \(shifts[p] - shifts[0]) vs planted \(planted), truth \(truth[p]) \(truth[0])")
        }
        // the coarse step puts every maximum on the same CHANNEL: the re-estimated centres of the aligned image are equal
        let centres = try EELSAlignment.zeroLossPeakCentre(result.aligned).compactMap { $0 }
        #expect(centres.max()! - centres.min()! <= 1e-9)
        #expect(abs(centres[0]) <= 0.1 + 1e-9, "calibrate: the common peak is within a channel of 0 eV")
        // the diagnostic: the initial centres are the channel nearest each planted centre
        for p in 0..<12 { #expect(abs(result.initialCentreEV[p]! - truth[p]) <= 0.05 + 1e-9) }
    }

    @Test func testMaskedPixelsAreNotShiftedAndReportNil() throws {
        let image = try Eels16.lowLoss()
        let result = try EELSAlignment.alignZeroLossPeak(image, mask: Eels16.alignMask)
        #expect(result.shiftEV[1] == nil && result.shiftEV[10] == nil)
        #expect(result.initialCentreEV[1] == nil)
        #expect(result.shiftEV[0] != nil)
    }

    /// The 4 x 3 map of the reference tests, 40 channels of 0.5 eV: a zero-loss peak on channel 10 plus `planted` (channels), and nothing at all in
    /// pixel 0 when `emptyFirst`. The numbers below are exSpy 0.3.2's own (HyperSpy 2.4.0) on it, from tools/eels-chain/reference_pixel.py.
    private func plantedMap(emptyFirst: Bool, offset: Double = -5) throws -> LowLossSpectrumImage {
        let planted = [0, 0, 0.5, 1, 0, 0.25, -0.5, 2, 0, 1.5, -1, 0]
        var counts = [Double]()
        for p in 0..<12 {
            counts += (0..<40).map { emptyFirst && p == 0 ? 0 : 1000 * exp(-pow((Double($0) - 10 - planted[p]) / 1.5, 2)) + 1 }
        }
        return try LowLossSpectrumImage(nx: 4, ny: 3, channels: 40, counts: counts, energyOffsetEV: offset, energyScaleEV: 0.5)
    }

    /// The subpixel pass compares with the first pixel the mask leaves. exSpy compares with (0, 0) unless the user names another; an empty, masked
    /// pixel there moves every other spectrum by the whole window: -5.5 eV at its default, these shifts with `reference_indices=(1, 0)`.
    @Test(arguments: [true, false]) func testAMaskedFirstPixelIsNotTheReference(calibrate: Bool) throws {
        let expected = [0.090909, -0.075758, -0.409091, 0.090909, 0.007576, 0.424242, -0.909091, 0.090909, -0.575758, 0.590909, 0.090909]
        let result = try EELSAlignment.alignZeroLossPeak(try plantedMap(emptyFirst: true), mask: (0..<12).map { $0 == 0 },
                                                         options: ZeroLossAlignmentOptions(calibrate: calibrate, crop: false))
        #expect(result.shiftEV[0] == nil)
        for p in 1..<12 { #expect(isEqual(try #require(result.shiftEV[p]), expected[p - 1], accuracy: 1e-6), "pixel \(p)") }
    }

    /// `referencePixel` is exSpy's `reference_indices`: pixel 2, whose peak lies between two channels, gives other shifts than the default pixel 0.
    /// The last case has no mask and nothing in pixel 0: naming a pixel with a peak is what an app does when the first has none.
    @Test func testTheReferencePixelIsTheCallersChoice() throws {
        let cases: [(emptyFirst: Bool, reference: Int?, shifts: [Double], offset: Double)] = [
            (false, nil, [0.083333, 0.083333, -0.083333, -0.416667, 0.083333, 0, 0.416667, -0.916667, 0.083333, -0.583333, 0.583333, 0.083333], -5),
            (false, 2, [0.25, 0.25, 0.083333, -0.25, 0.25, 0.166667, 0.583333, -0.75, 0.25, -0.416667, 0.75, 0.25], -5.166667),
            (true, 1, [-0.833333, -0.333333, -0.5, -0.833333, -0.333333, -0.416667, 0, -1.333333, -0.333333, -1, 0.166667, -0.333333], -4.125),
        ]
        for c in cases {
            let result = try EELSAlignment.alignZeroLossPeak(try plantedMap(emptyFirst: c.emptyFirst),
                                                             options: ZeroLossAlignmentOptions(crop: false, referencePixel: c.reference))
            for p in 0..<12 { #expect(isEqual(try #require(result.shiftEV[p]), c.shifts[p], accuracy: 1e-6), "reference \(String(describing: c.reference)), pixel \(p)") }
            #expect(isEqual(result.aligned.energyOffsetEV, c.offset, accuracy: 1e-6))
        }
        for outside in [-1, 12] {
            #expect(throws: EELSAlignmentError.invalidOption("the reference pixel \(outside) is outside the image")) {
                try EELSAlignment.alignZeroLossPeak(try plantedMap(emptyFirst: false), options: ZeroLossAlignmentOptions(referencePixel: outside))
            }
        }
    }

    /// With `crop`, the default, the reference is read from the map the first pass has already cropped.
    @Test func testTheReferencePixelIsReadFromTheCroppedMap() throws {
        let shifts = [0.166667, 0.166667, 0, -0.333333, 0.166667, 0.083333, 0.5, -0.833333, 0.166667, -0.5, 0.666667, 0.166667]
        let result = try EELSAlignment.alignZeroLossPeak(try plantedMap(emptyFirst: false), options: ZeroLossAlignmentOptions(referencePixel: 5))
        for p in 0..<12 { #expect(isEqual(try #require(result.shiftEV[p]), shifts[p], accuracy: 1e-6), "pixel \(p)") }
        #expect(isEqual(result.aligned.energyOffsetEV, -3.5, accuracy: 1e-6))
        #expect(result.aligned.channels == 34)
    }

    /// A pixel the caller names is the reference even when the mask leaves it out, as in exSpy.
    @Test func testANamedReferenceMayBeMasked() throws {
        let shifts: [Double?] = [1, 1, nil, 0.5, 1, 0.833333, 1.25, nil, 1, 0.25, 1.5, 1]
        let result = try EELSAlignment.alignZeroLossPeak(try plantedMap(emptyFirst: false), mask: (0..<12).map { $0 == 2 || $0 == 7 },
                                                         options: ZeroLossAlignmentOptions(crop: false, referencePixel: 7))
        for p in 0..<12 {
            guard let shift = shifts[p] else { #expect(result.shiftEV[p] == nil, "pixel \(p)"); continue }
            #expect(isEqual(try #require(result.shiftEV[p]), shift, accuracy: 1e-6), "pixel \(p)")
        }
        #expect(isEqual(result.aligned.energyOffsetEV, -6, accuracy: 1e-6))
    }

    /// As exSpy, the signal range does not follow the peak, here stored at -8 eV with a window of -12 to -4 eV. Calibrated, the peak is at 0 after
    /// the first pass and the window holds background: the offset ends 4.5 eV off. Not calibrated, the correlation looks at -20 to -12 eV.
    /// Either way the subpixel pass refines nothing: the shifts are those of the first pass.
    @Test(arguments: [(true, -0.5), (false, -13)]) func testTheSignalRangeDoesNotFollowThePeak(calibrate: Bool, offset: Double) throws {
        let shifts = [0.083333, 0.083333, 0.083333, -0.416667, 0.083333, 0.083333, 0.583333, -0.916667, 0.083333, -0.416667, 0.583333, 0.083333]
        let result = try EELSAlignment.alignZeroLossPeak(try plantedMap(emptyFirst: false, offset: -13),
                                                         options: ZeroLossAlignmentOptions(calibrate: calibrate, signalRangeEV: -12 ... -4, crop: false))
        for p in 0..<12 { #expect(isEqual(try #require(result.shiftEV[p]), shifts[p], accuracy: 1e-6), "pixel \(p)") }
        #expect(isEqual(result.aligned.energyOffsetEV, offset, accuracy: 1e-6))
        // With `crop`, the default, the first pass has cut the window off the axis: refused, as exSpy raises.
        #expect(throws: EELSAlignmentError.self) {
            try EELSAlignment.alignZeroLossPeak(try plantedMap(emptyFirst: false, offset: -13),
                                                options: ZeroLossAlignmentOptions(calibrate: calibrate, signalRangeEV: -12 ... -4))
        }
    }

    /// The mean centre is NumPy's nanmean (pairwise sum, 8 accumulators from 8 elements): the coarse shift of each pixel is bit-for-bit
    /// `-z + mean` with that mean. (HyperSpy's shifts of pixels near the mean are tiny non-zero numbers for the same reason; a left-to-right sum
    /// gives another mean in the last bit, and a crop index that sits on an integer number of channels can then move by one.)
    @Test func testTheMeanCentreIsSummedLikeNumPy() throws {
        var counts = [Double]()
        let channelOfPeak = (0..<37).map { 8 + (($0 * 7) % 11) }                    // irregular centres, 37 pixels
        for c in channelOfPeak { counts += (0..<60).map { $0 == c ? 100 : 1 } }
        let image = try LowLossSpectrumImage(nx: 37, ny: 1, channels: 60, counts: counts, energyOffsetEV: -1.3, energyScaleEV: 0.07)
        let result = try EELSAlignment.alignZeroLossPeak(image, options: ZeroLossAlignmentOptions(calibrate: false, subpixel: false, crop: false))
        let z = try EELSAlignment.zeroLossPeakCentre(image).map { $0! }
        let mean = z.withUnsafeBufferPointer { NumpySum.pairwise($0.baseAddress!, count: $0.count) } / Double(z.count)
        for p in 0..<37 { #expect(result.shiftEV[p] == -z[p] + mean, "pixel \(p)") }
    }

    @Test func testInterpolationPointsAreBounded() throws {
        let image = try Eels16.lowLoss()
        #expect(throws: EELSAlignmentError.self) { try EELSAlignment.alignZeroLossPeak(image, options: ZeroLossAlignmentOptions(interpolationPoints: Int.max)) }
        #expect(throws: EELSAlignmentError.self) { try EELSAlignment.estimateShift(image, fromEV: -3, toEV: 3, interpolationPoints: 1001) }
    }

    @Test func testAlsoAlignedImagesReportTheirOwnKeptChannels() throws {
        let image = try Eels16.lowLoss()
        let core = try Eels16.coreLoss()
        let result = try EELSAlignment.alignZeroLossPeak(image, alsoAlign: [core])
        #expect(result.alsoKeptChannels.count == 1)
        #expect(result.alsoKeptChannels[0].count == result.alsoAligned[0].channels)
        #expect(result.keptChannels.count == result.aligned.channels)
    }
}
