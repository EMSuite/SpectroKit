//
//  EELSTrapRefusalTests.swift
//  Role: a NaN window, an overflowing size or a too-short spectrum reaching SpectroEELS gives no channel or a refusal, never a trap
//        (EMSuite/SpectroKit#103). One test per site the review named.
//  Red before: `Int(NaN)` on a dragged background window; a reversed `ClosedRange` from a gap wider than the window; `n + extension` and
//  `c + offset` overflowed; a Savitzky-Golay window longer than the spectrum trapped in `precondition`.
//

import Foundation
import Testing
import SpectroEELS

struct EELSTrapRefusalTests {

    @Test func aWindowThatIsNotANumberOrFarPastTheAxisHasNoChannelOrIsClamped() {
        #if !DEBUG   // the standard library itself stops a debug build at such a range, and with it the whole test process
        let nan = ClosedRange<Double>(uncheckedBounds: (lower: .nan, upper: .nan))
        #expect(EdgeWindows.rows(nan, offset: 0, scale: 1, size: 10).isEmpty)
        #endif
        #expect(EdgeWindows.rows(0...5, offset: 0, scale: .nan, size: 10).isEmpty)
        #expect(EdgeWindows.rows(-1e300...1e300, offset: 0, scale: 1, size: 10) == 0..<10)
        #expect(EdgeWindows.rows(2...4, offset: 0, scale: 1, size: 10) == 2..<5)
        #expect(EdgeWindows.rows(2...4, offset: 0, scale: 1, size: 0).isEmpty)
    }

    @Test func aDefaultBackgroundWindowWithAGapWiderThanItIsOrderedAndANaNOnsetIsNone() {
        #expect(EELSEdgeQuantification.defaultBackgroundWindow(onsetEV: 100, belowOnsetEV: 2, gapEV: 10) == 90...98)
        #expect(EELSEdgeQuantification.defaultBackgroundWindow(onsetEV: .nan) == 0...0)
        #expect(EELSEdgeQuantification.defaultBackgroundWindow(onsetEV: 284) == 234...279)
    }

    private func image(channels: Int = 40) throws -> CoreLossSpectrumImage {
        try CoreLossSpectrumImage(nx: 1, ny: 1, channels: channels, counts: (0..<channels).map { 1000 / Double($0 + 1) },
                                  energyOffsetEV: 100, energyScaleEV: 0.5)
    }

    @Test func anExtrapolationPastIntIsRefused() throws {
        let img = try image()
        #expect(throws: EELSDeconvolutionError.self) {
            try EELSSpectrumOps.powerLawExtrapolation(img, windowChannels: 10, extrapolationChannels: Int.max)
        }
    }

    /// 2^38 channels are 2 TiB of Doubles: within Int, past any machine's memory (#138). Before, the guard let 2^40 values
    /// through and the allocation ended the process.
    @Test func anExtrapolationPastTheMemoryLimitIsRefused() throws {
        let img = try image()
        #expect(EELSSpectrumOps.defaultMemoryLimit == Int(ProcessInfo.processInfo.physicalMemory / 2))
        #expect(throws: EELSMemoryLimitError(neededBytes: ((1 << 38) + 40) * 8, limitBytes: EELSSpectrumOps.defaultMemoryLimit)) {
            try EELSSpectrumOps.powerLawExtrapolation(img, windowChannels: 10, extrapolationChannels: 1 << 38)
        }
        #expect(try EELSSpectrumOps.powerLawExtrapolation(img, windowChannels: 10, extrapolationChannels: 1024).image.channels == 1064)
    }

    /// An app on an iPad says how much it may use: 40 + 24 channels are 512 bytes.
    @Test func theCallersMemoryLimitHoldsToTheByte() throws {
        let img = try image()
        func extended(_ limit: Int) throws -> CoreLossSpectrumImage {
            try EELSSpectrumOps.powerLawExtrapolation(img, windowChannels: 10, extrapolationChannels: 24, memoryLimit: limit).image
        }
        #expect(try extended(512).counts == EELSSpectrumOps.powerLawExtrapolation(img, windowChannels: 10, extrapolationChannels: 24).image.counts)
        let refused = EELSMemoryLimitError(neededBytes: 512, limitBytes: 511)
        #expect(throws: refused) { try extended(511) }
        #expect(EELSMemoryLimitError(neededBytes: (3 << 29) + 8, limitBytes: 3 << 29).errorDescription
            == "Continuing the spectra past their last channel needs 1.6 GB of memory, and 1.5 GB may be used for it. Crop or bin the spectrum image before opening it.")
    }

    @Test func aTaperOffsetPastIntIsRefused() throws {
        let img = try image()
        #expect(throws: EELSDeconvolutionError.tooFewChannels(40)) { try EELSSpectrumOps.hanningTaper(img, channels: 5, offset: Int.max) }
        #expect(throws: EELSDeconvolutionError.tooFewChannels(40)) { try EELSSpectrumOps.hanningTaper(img, channels: 30, offset: 11) }
        #expect(try EELSSpectrumOps.hanningTaper(img, channels: 30, offset: 10).taperedChannels == 30)
    }

    @Test func aSavitzkyGolayWindowLongerThanTheSpectrumIsRefused() throws {
        let sg = try SavitzkyGolayFirstDerivative(windowLength: 7, polynomialOrder: 2, delta: 1)
        let row: [Double] = [1, 2, 3]
        row.withUnsafeBufferPointer { f in
            #expect(throws: EELSThicknessError.self) { try sg.edgeTable(nx: 1, ny: 1, row: { _ in f }) }
            var out = [Double](repeating: 0, count: 3)
            _ = out.withUnsafeMutableBufferPointer { o in
                #expect(throws: EELSThicknessError.self) { try sg.apply(f, into: o) }
            }
        }
    }
}
