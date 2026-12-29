//
//  DarkLevelTests.swift
//  Role: `logRatio(darkLevel:)` (SpectroKit#177): a constant that the detector adds to every channel is taken off before the two sums. exSpy has
//        no such option; its answer to `s - level` is the reference (ThicknessPinsTests holds the kit to it), planted counts are the truth here.
//

import Foundation
import Testing
import SpectroTestSupport
import SpectroEELS
import SpectroCore

struct DarkLevelTests {

    private func raised(_ image: LowLossSpectrumImage, by level: Double) throws -> LowLossSpectrumImage {
        try LowLossSpectrumImage(nx: image.nx, ny: image.ny, channels: image.channels, counts: image.counts.map { $0 + level },
                                 energyOffsetEV: image.energyOffsetEV, energyScaleEV: image.energyScaleEV)
    }

    /// One pixel of 40 channels from -5 eV at 1 eV: 1000 counts in the five channels below 0 eV, 10 in each of the others.
    private func step(plus level: Double = 0) throws -> LowLossSpectrumImage {
        try LowLossSpectrumImage(nx: 1, ny: 1, channels: 40, counts: ([Double](repeating: 1000, count: 5) + [Double](repeating: 10, count: 35)).map { $0 + level },
                                 energyOffsetEV: -5, energyScaleEV: 1)
    }

    /// The planted noisy image holds whole counts, so 64 more in every channel come off again without a rounding: every number is the one of
    /// the image without them. Left in, they add to every pixel. Mutation: the level taken off I_t alone, off I_0 alone, or added;
    /// left in for the threshold search (four of the pixels then stop at another channel, by the last digits of a derivative).
    @Test(arguments: [ThresholdRule.fixed(4.5), .estimated(windowLength: 0)])
    func aLevelComesOffWithoutATrace(rule: ThresholdRule) throws {
        let clean = try EELSFixtures.image("planted-noisy")
        let want = try EELSThickness.logRatio(clean, threshold: rule, meanFreePath: .given(120))
        let got = try EELSThickness.logRatio(try raised(clean, by: 64), threshold: rule, meanFreePath: .given(120), darkLevel: 64)
        let left = try EELSThickness.logRatio(try raised(clean, by: 64), threshold: rule)
        #expect(want.darkLevel == 0); #expect(got.darkLevel == 64)
        for p in want.pixels.indices {
            let a = want.pixels[p], b = got.pixels[p]
            #expect(b.thresholdChannel == a.thresholdChannel, "pixel \(p): the level comes off before the derivative")
            #expect(b.i0 == a.i0, "pixel \(p)"); #expect(b.iTotal == a.iTotal, "pixel \(p)"); #expect(b.tOverLambda == a.tOverLambda, "pixel \(p)")
            #expect(b.thicknessNM == a.thicknessNM, "pixel \(p)"); #expect(b.zlpCentreEV == a.zlpCentreEV, "pixel \(p)")
            #expect(left.pixels[p].tOverLambda.orFail() > a.tOverLambda.orFail() + 0.05, "pixel \(p): a level left in looks like thickness")
            #expect(b.sigmaCounting.orFail() > a.sigmaCounting.orFail(), "pixel \(p): the recorded counts scatter more")
        }
    }

    /// Single-precision counts are widened before the level comes off: the same numbers. Mutation: the subtraction in Float.
    @Test func aFloatCubeGivesTheSame() throws {
        let image = try step(plus: 0.1)
        let float = try LowLossSpectrumImage(nx: 1, ny: 1, channels: 40, counts: image.counts.map(Float.init), energyOffsetEV: -5, energyScaleEV: 1)
        let widened = try LowLossSpectrumImage(nx: 1, ny: 1, channels: 40, counts: float.counts, energyOffsetEV: -5, energyScaleEV: 1)
        #expect(try EELSThickness.logRatio(float, threshold: .fixed(0), darkLevel: 0.1).pixels == EELSThickness.logRatio(widened, threshold: .fixed(0), darkLevel: 0.1).pixels)
    }

    /// The error by hand: 5 channels of 1100 recorded counts below, 35 of 110 above, X = 5350, Y = 5000. Mutation: 1/Y - 1/X kept, or the two
    /// recorded sums exchanged.
    @Test func theErrorComesFromTheRecordedCounts() throws {
        let px = try EELSThickness.logRatio(try step(plus: 100), threshold: .fixed(0), darkLevel: 100).pixels[0]
        #expect(px.i0 == 5000); #expect(px.iTotal == 5350)
        let below = 5500.0, above = 3850.0, x = 5350.0, y = 5000.0
        let variance = below * pow(1 / x - 1 / y, 2) + above / (x * x)
        #expect(relativeDifference(px.sigmaCounting.orFail(), variance.squareRoot()) < 1e-12)
        let without = try EELSThickness.logRatio(try step(), threshold: .fixed(0)).pixels[0]
        #expect(without.sigmaCounting == (1 / 5000.0 - 1 / 5350.0).squareRoot(), "no level, no other number")
    }

    /// The same error as a scatter: 20 000 Poisson draws of one spectrum on a level. Its standard deviation is known to 0.5 %, so 3 % is six of
    /// those. The formula without the level is less than half as large here.
    @Test func theErrorIsTheScatterOfDrawnCounts() throws {
        var draw = Xoshiro256StarStar(seed: 177)
        let mean = try step(plus: 100).counts, draws = 20_000
        var counts = [Double](); counts.reserveCapacity(draws * 40)
        for _ in 0..<draws { for m in mean { counts.append(draw.poisson(m)) } }
        let image = try LowLossSpectrumImage(nx: draws, ny: 1, channels: 40, counts: counts, energyOffsetEV: -5, energyScaleEV: 1)
        let values = try EELSThickness.logRatio(image, threshold: .fixed(0), darkLevel: 100).pixels.map { $0.tOverLambda.orFail() }
        let average = values.reduce(0, +) / Double(draws)
        let scatter = (values.reduce(0) { $0 + ($1 - average) * ($1 - average) } / Double(draws - 1)).squareRoot()
        let stated = try EELSThickness.logRatio(try step(plus: 100), threshold: .fixed(0), darkLevel: 100).pixels[0].sigmaCounting.orFail()
        #expect(abs(scatter / stated - 1) < 0.03, "\(scatter) drawn, \(stated) stated")
        #expect((1 / 5000.0 - 1 / 5350.0).squareRoot() < 0.5 * scatter)
    }

    /// A level above the counts leaves nothing to take a logarithm of: the reasons are the ones an image without a level has.
    @Test func aLevelAboveTheCountsLeavesNoNumber() throws {
        let noZeroLoss = try EELSThickness.logRatio(try step(), threshold: .fixed(0), darkLevel: 1000).pixels[0]
        #expect(noZeroLoss.tOverLambda == nil); #expect(noZeroLoss.unavailable == .zeroLossIntensityNotPositive)
        let noTotal = try EELSThickness.logRatio(try step(), threshold: .fixed(0), darkLevel: 200).pixels[0]
        #expect(noTotal.i0 == 4000); #expect(noTotal.iTotal == -2650)
        #expect(noTotal.tOverLambda == nil); #expect(noTotal.unavailable == .totalIntensityNotPositive)
    }

    /// A level with a fraction, in the search for the threshold too: every number is, to the last bit, the one of the image that had the level taken
    /// off before. Mutation: the search subtracts in single precision.
    @Test(arguments: [ThresholdRule.estimated(), .estimated(windowLength: 0)], [12.34, 0.1, -3.25])
    func aLevelWithAFractionIsTakenOffInDouble(rule: ThresholdRule, level: Double) throws {
        let high = try raised(try EELSFixtures.image("planted-noisy"), by: level)
        let before = try raised(high, by: -level)
        let want = try EELSThickness.logRatio(before, threshold: rule).pixels, got = try EELSThickness.logRatio(high, threshold: rule, darkLevel: level).pixels
        for (a, b) in zip(want, got) {
            #expect(b.thresholdChannel == a.thresholdChannel); #expect(b.i0 == a.i0); #expect(b.iTotal == a.iTotal); #expect(b.tOverLambda == a.tOverLambda)
        }
    }

    /// Where there is no specimen, nothing but the level lies above the threshold, and the noise puts I_t below I_0 in about half of the places. The
    /// recorded counts are counts all the same, so every place has its error, and it is the scatter. Mutation: I_t >= I_0 asked for.
    @Test func aPlaceWithoutSpecimenHasItsError() throws {
        var draw = Xoshiro256StarStar(seed: 178)
        let mean = [Double](repeating: 1100, count: 5) + [Double](repeating: 100, count: 35), draws = 20_000
        var counts = [Double](); counts.reserveCapacity(draws * 40)
        for _ in 0..<draws { for m in mean { counts.append(draw.poisson(m)) } }
        let image = try LowLossSpectrumImage(nx: draws, ny: 1, channels: 40, counts: counts, energyOffsetEV: -5, energyScaleEV: 1)
        let pixels = try EELSThickness.logRatio(image, threshold: .fixed(0), darkLevel: 100).pixels
        #expect(pixels.count { $0.iTotal < $0.i0.orFail() } > draws / 3, "setup: the noise puts I_t below I_0")
        #expect(pixels.allSatisfy { $0.sigmaCounting != nil && $0.sigmaUnavailable == nil })
        let values = pixels.map { $0.tOverLambda.orFail() }, average = values.reduce(0, +) / Double(draws)
        let scatter = (values.reduce(0) { $0 + ($1 - average) * ($1 - average) } / Double(draws - 1)).squareRoot()
        let stated = pixels.map { $0.sigmaCounting.orFail() }.reduce(0, +) / Double(draws)
        #expect(abs(scatter / stated - 1) < 0.03, "\(scatter) drawn, \(stated) stated")
    }

    /// A dark reference that took off too much leaves counts too low, and a level below 0 puts them back. What was counted is then at least what stands
    /// after it, so the error is the one without a level, also where the stored counts are below 0. Mutation: the stored counts scatter (0.0014 here
    /// at -9, no number at -20).
    @Test(arguments: [-9.0, -20])
    func aLevelBelowZeroHasTheErrorOfTheCountsPutBack(level: Double) throws {
        let px = try EELSThickness.logRatio(try step(plus: level), threshold: .fixed(0), darkLevel: level).pixels[0]
        #expect(px.tOverLambda == log(5350.0 / 5000.0))
        #expect(px.sigmaCounting == (1 / 5000.0 - 1 / 5350.0).squareRoot()); #expect(px.sigmaUnavailable == nil)
    }

    /// Counts below 0 above the threshold are no counts, with a level or without: no error, and the reason. Mutation: the root of a negative number.
    @Test func countsBelowZeroHaveNoError() throws {
        let counts = [Double](repeating: 1000, count: 5) + [Double](repeating: -10, count: 35)
        let image = try LowLossSpectrumImage(nx: 1, ny: 1, channels: 40, counts: counts, energyOffsetEV: -5, energyScaleEV: 1)
        for level in [0.0, 1, -1] {
            let px = try EELSThickness.logRatio(image, threshold: .fixed(0), darkLevel: level).pixels[0]
            #expect(px.tOverLambda != nil); #expect(px.sigmaCounting == nil); #expect(px.sigmaUnavailable == .totalBelowZeroLoss, "level \(level)")
        }
    }

    @Test func aLevelThatCannotComeOffIsRefused() throws {
        for bad in [Double.nan, .infinity, -.infinity, -1e308] {
            #expect { _ = try EELSThickness.logRatio(try step(), threshold: .fixed(0), darkLevel: bad) } throws: {
                if case EELSThicknessError.invalidDarkLevel(let why) = $0 { !why.isEmpty } else { false }
            }
        }
        #expect { _ = try EELSThickness.logRatio(try step(), zeroLoss: try step(), darkLevel: 1) } throws: {
            if case EELSThicknessError.invalidDarkLevel(let why) = $0 { why.contains("zero-loss") } else { false }
        }
        #expect(throws: Never.self) { _ = try EELSThickness.logRatio(try step(), zeroLoss: try step(), darkLevel: 0) }
    }
}
