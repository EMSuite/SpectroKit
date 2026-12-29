import Foundation
import Testing
import SpectroTestSupport
import SpectroCore
import SpectroEDX

/// v5.0 R3: the Quantify verb on the simulated tiny GMS fixture (`demo-edx-tiny.dm4` + truth): the pooled fit, its
/// sigma as named terms, at% only with a k source, absorption refused where the geometry is unknown.
@MainActor
struct SpectroscopyQuantifyTests {

    static let fixtures = FixtureDirs.fixtures(of: "SpectroCoreTests")
    static let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/SpectroEDX/Resources/Spectroscopy")
    static let tables = try! QuantificationTables(directory: resources)

    static func image() throws -> LoadedSpectrumImage {
        try #require(try SpectrumImageOpener.openGMSEDS(path: fixtures.appendingPathComponent("demo-edx-tiny.dm4").path))
    }

    /// Truth: the summed expected counts of the named component over the whole map.
    static func truthArea(_ component: String) throws -> Double {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("demo-edx-tiny.truth.json"))
        let t = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let names = try #require(t["component_names"] as? [String])
        let arrays = try #require(t["arrays"] as? [String: Any])
        let comp = try #require(arrays["component_expected_counts"] as? [[[Double]]])
        let i = try #require(names.firstIndex(of: component))
        return comp[i].flatMap { $0 }.reduce(0, +)
    }

    static func method(elements: [(String, QuantificationMethod.ElementRole)] = [("Al", .quantify), ("Mg", .quantify), ("Si", .quantify), ("Cu", .quantify), ("O", .fitOnly), ("Ga", .fitOnly)]) -> QuantificationMethod {
        var m = QuantificationMethod()
        m.background = .empiricalWithAlEdge; m.estimator = .leastSquares   // the Al-matrix continuum this was measured with (no longer the default)
        m.elements = elements.map { QuantificationMethod.ElementState(symbol: $0.0, role: $0.1, isManual: false) }
        m.beamEnergyKeV = 200          // the GMS EDS object does not state it
        return m
    }

    static func input(_ method: QuantificationMethod, image: LoadedSpectrumImage) -> PooledQuantificationInput {
        PooledQuantificationInput(counts: image.sum(mask: nil), axis: image.energyAxis, method: method, metadata: image.metadata,
                                  regionName: "Whole map", pixelCount: image.metadata.pixelCount)
    }

    // MARK: - R7 (wp3e item 2): the misfit is shown and exported

    /// "chi2_r 54.8 (Pearson)" beside the result and the footer line "sigma is counting statistics alone where chi2_r is 1 or less; this fit is at <x>",
    /// which the export carries. Mutation: drop `footer.append(sigmaFitLine(...))` in `PooledQuantifier.run` - red.
    @Test func testTheFitsChiSquaredIsShownAndExportedBesideTheSigmaScope() throws {
        let r = try PooledQuantifier.run(Self.input(Self.method(), image: try Self.image()), tables: Self.tables)
        let x = PooledQuantifier.qualityText(label: r.qualityLabel, value: r.quality)
        #expect(r.qualityText == x)
        #expect(x.hasPrefix("\u{03C7}\u{00B2}\u{1D63} ") && x.hasSuffix(" (Pearson)"), "\(x)")
        let value = x.dropFirst(4).dropLast(" (Pearson)".count)
        #expect(isEqual(Double(value) ?? -1, r.quality, accuracy: 0.5))
        let line = try #require(r.footerLines.first { $0.hasPrefix("\u{03C3} is counting statistics alone where \u{03C7}\u{00B2}\u{1D63} is 1 or less; this fit is at ") }, "\(r.footerLines)")
        #expect(line.hasSuffix(String(value) + " (Pearson)"), "\(line)")
        #expect(SpectroscopyExport.csv(r, regionName: "w").contains("# " + line))
        // The formatting: 2 decimals under 10, 1 under 100, none above; a deviance fit says so.
        #expect(PooledQuantifier.qualityText(label: "\u{03C7}\u{00B2}\u{1D63} (Pearson)", value: 54.83) == "\u{03C7}\u{00B2}\u{1D63} 54.8 (Pearson)")
        #expect(PooledQuantifier.qualityText(label: "\u{03C7}\u{00B2}\u{1D63} (Pearson)", value: 3318.4) == "\u{03C7}\u{00B2}\u{1D63} 3318 (Pearson)")
        #expect(PooledQuantifier.qualityText(label: "reduced deviance", value: 1.024) == "reduced deviance 1.02")
        #expect(PooledQuantifier.sigmaFitLine(label: "reduced deviance", value: 1.024) == "\u{03C3} is counting statistics alone where reduced deviance is 1 or less; this fit is at 1.02")
        // A line enlarged for the channels around it can stand below a whole fit under 1 (SpectroKit#169).
        #expect(PooledQuantifier.sigmaFitLine(label: "reduced deviance", value: 0.98, listed: true)
            == "\u{03C3} is counting statistics alone where reduced deviance is 1 or less and the line is not listed below; this fit is at 0.98")
        #expect(!PooledQuantifier.sigmaFitLine(label: "reduced deviance", value: 5, listed: true).contains("listed"))
        // Compared as it is shown: 1.004 reads 1.00.
        #expect(PooledQuantifier.sigmaFitLine(label: "reduced deviance", value: 1.004, listed: true).contains("not listed below; this fit is at 1.00"))
        #expect(!PooledQuantifier.sigmaFitLine(label: "reduced deviance", value: 1.006, listed: true).contains("listed"))
        // At few counts a right fit has more than 1.
        #expect(PooledQuantifier.sigmaFitLine(label: "reduced deviance", value: 1.13, rightFit: 1.146)
            == "\u{03C3} is counting statistics alone where reduced deviance is 1.15 or less, what a right fit has with so few counts in many channels; this fit is at 1.13")
        #expect(PooledQuantifier.sigmaFitLine(label: "reduced deviance", value: 1.13, listed: true, rightFit: 1.146).contains("so few counts in many channels and the line is not listed below"))
    }

    // MARK: - The pooled fit against truth

    /// The fixture's pooled whole map (24 px, ~700 counts): every quantified area lies within 2 sigma of the planted truth.
    /// Measured 2026-10-06 (scratch run): Al 467.4 +- 46.7 vs 477.6; Mg 27.5 +- 9.7 vs 18.4; Si 48.5 +- 8.2 vs 41.4;
    /// Cu 4.7 +- 2.6 vs 0.34 (1.7 sigma), so 2 sigma is the bar, not 1.
    /// Mutation: the row's net multiplied by 1.5 in `PooledQuantifier.run` - red (Al is 47 sigma... 0.5 * 478 / 47 = 5 sigma off).
    @Test func testPooledAreasAreWithinTwoSigmaOfTruth() throws {
        let image = try Self.image()
        let r = try PooledQuantifier.run(Self.input(Self.method(), image: image), tables: Self.tables)
        #expect(r.rows.map(\.element) == ["Al", "Mg", "Si", "Cu"])
        for (el, comp) in [("Al", "Al_Ka"), ("Mg", "Mg_Ka"), ("Si", "Si_Ka"), ("Cu", "Cu_Ka")] {
            let row = try #require(r.rows.first { $0.element == el })
            let truth = try Self.truthArea(comp)
            #expect(row.sigma > 0, "\(el)")
            #expect(abs(row.net - truth) <= (2 * row.sigma), "\(el): fit \(row.net) +- \(row.sigma), truth \(truth)")
        }
        // The k-free ratios are areas over the reference's (Al, the largest): the reference is exactly 1 with no sigma.
        #expect(r.referenceElement == "Al")
        let al = try #require(r.rows.first { $0.element == "Al" }), mg = try #require(r.rows.first { $0.element == "Mg" })
        #expect(al.kFreeRatio == 1); #expect(al.kFreeSigma == nil)
        #expect(isEqual(try #require(mg.kFreeRatio), mg.net / al.net, accuracy: 1e-12))
        #expect((try #require(mg.kFreeSigma)) > 0)
        // Fit quality and the plot curves: model and background exist where the fit ran and are zero elsewhere.
        #expect(r.qualityLabel == "\u{03C7}\u{00B2}\u{1D63} (Pearson)")
        #expect(r.quality.isFinite && r.quality > 0)
        #expect(r.plotModel.count == image.energyAxis.size)
        #expect(r.plotModel[0] == 0); #expect(r.plotModel[r.fit.channels.lowerBound + 40] > 0)
        #expect(r.plotBackground[r.fit.channels.lowerBound + 40] > 0)
    }

    /// The Expert estimator is Poisson ML; the footer names it and the quality is a deviance.
    /// Mutation: `method.estimator` ignored in `settings(axis:)` - red.
    @Test func testPoissonMLIsNamedAndReportsADeviance() throws {
        var m = Self.method(); m.estimator = .poissonMaximumLikelihood
        let r = try PooledQuantifier.run(Self.input(m, image: try Self.image()), tables: Self.tables)
        #expect(r.qualityLabel == "reduced deviance")
        #expect(r.footerLines[0].lowercased().contains("poisson"), "\(r.footerLines[0])")
    }

    // MARK: - Absorption

    private static func veloxMetadata(from m: SpectrumImageMetadata, tilt: Double? = -16.87) -> SpectrumImageMetadata {
        var v = m
        v.origin = .veloxEMD
        v.alphaTiltDegrees = tilt
        v.betaTiltDegrees = 0
        v.detectors = [(45.0, 0.4), (135.0, 0.2), (225.0, 0.1), (315.0, 0.3)].enumerated().map { i, a in
            SpectrumDetectorSegment(name: "SuperXG1\(i + 1)", azimuthDegrees: a.0, elevationDegrees: 22, solidAngle: a.1)
        }
        return v
    }

    /// GMS: refused with the reason (the tilt and the segments are not read yet), at% still produced without the
    /// correction and the footer says so. Mutation: the GMS guard in `geometry(_:_:)` removed - the single GMS segment
    /// then needs a tilt and the reason changes to the tilt's, red.
    @Test func testAbsorptionIsRefusedOnAGMSFileWithTheReason() throws {
        let image = try Self.image()
        #expect(image.metadata.origin == .gmsDM4)
        var m = Self.method(); m.thickness = .init(nanometres: 80, sigmaNanometres: 15)   // a thickness does not rescue it
        let r = try PooledQuantifier.run(Self.input(m, image: image), tables: Self.tables)
        guard case .refused(let why) = r.absorption else { Issue.record("\(r.absorption)"); return }
        #expect(why.contains("GMS") && why.contains("tilt"), "\(why)")
        #expect(r.hasAbundance, "at% is computed without the correction, never withheld silently")
        #expect(r.footerLines.contains { $0.hasPrefix("absorption: not applied") && $0.contains("GMS") })
        #expect(try #require(r.rows.first { $0.element == "Mg" }).atomicTermsText.contains("absorption not applied"))
    }

    /// Velox-style metadata: applied with its geometry summary, a thickness term and an absorption term; a missing tilt
    /// or a missing thickness is refused with its own reason; off is off.
    /// Mutation: the thickness term left 0 (the `ThicknessPropagation` call removed) - red.
    @Test func testAbsorptionAppliesWithGeometryTiltAndThickness() throws {
        let image = try Self.image()
        let meta = Self.veloxMetadata(from: image.metadata)
        var input = Self.input({ var m = Self.method(); m.thickness = .init(nanometres: 80, sigmaNanometres: 15); return m }(), image: image)
        input.metadata = meta
        let withAbs = try PooledQuantifier.run(input, tables: Self.tables)
        guard case .applied(let s) = withAbs.absorption else { Issue.record("\(withAbs.absorption)"); return }
        #expect(s.contains("4 segments") && s.contains("80 \u{00B1} 15 nm") && s.contains("badged"), "\(s)")
        let mg = try #require(withAbs.rows.first { $0.element == "Mg" })
        #expect((try #require(mg.atomicTerms)[.thickness]) > 0)
        // The AM-vs-GM spread is a model spread, printed beside the sigma and kept OUT of the terms and the total.
        #expect((try #require(mg.atomicTerms)[.absorption]) == 0)
        #expect((try #require(mg.absorptionSpreadAtomic)) > 0)
        #expect(mg.atomicTermsText.contains("thickness ") && mg.atomicTermsText.contains("absorption model spread (AM vs GM)")
                      && mg.atomicTermsText.contains("not in the total") && !mg.atomicTermsText.contains("not applied"), "\(mg.atomicTermsText)")
        let q = try #require(mg.atomicTerms)
        #expect(isEqual(try #require(mg.atomicSigma), (pow(q[.counting], 2) + pow(q[.k], 2) + pow(q[.thickness], 2)).squareRoot() * mg.atomicPercent!, accuracy: 1e-9))
        // The correction raises the light elements relative to the uncorrected composition.
        var off = input; off.method.absorptionCorrection = false
        let without = try PooledQuantifier.run(off, tables: Self.tables)
        #expect(without.absorption == .off)
        #expect((try #require(mg.atomicPercent)) != (try #require(without.rows.first { $0.element == "Mg" }?.atomicPercent)))

        // No thickness sigma typed: said so, not "thickness 0.0 %".
        var noSigma = input; noSigma.method.thickness = .init(nanometres: 80, sigmaNanometres: 0)
        let ns = try #require(try PooledQuantifier.run(noSigma, tables: Self.tables).rows.first { $0.element == "Mg" })
        #expect(ns.atomicTermsText.contains("thickness \u{03C3} not typed"), "\(ns.atomicTermsText)")

        var noTilt = input; noTilt.metadata = Self.veloxMetadata(from: image.metadata, tilt: nil)
        guard case .refused(let a) = try PooledQuantifier.run(noTilt, tables: Self.tables).absorption else { Issue.record(); return }
        #expect(a.lowercased().contains("tilt"), "\(a)")
        var noT = input; noT.method.thickness = nil
        guard case .refused(let b) = try PooledQuantifier.run(noT, tables: Self.tables).absorption else { Issue.record(); return }
        #expect(b.contains("no thickness"), "\(b)")
    }

    /// The footer names the density the correction used (SpectroKit#62): the elements' mean, which moves nothing, or the typed one, which corrects
    /// more when it is higher. Al, Mg, Si and Cu are solids, so there is no warning about gases. A density that is no density is refused.
    @Test func testTheFooterNamesTheDensity() throws {
        let image = try Self.image()
        var input = Self.input({ var m = Self.method(); m.thickness = .init(nanometres: 80, sigmaNanometres: 15); return m }(), image: image)
        input.metadata = Self.veloxMetadata(from: image.metadata)
        func mg(_ r: PooledQuantification) throws -> Double { try #require(r.rows.first { $0.element == "Mg" }?.atomicPercent) }
        func footer(_ r: PooledQuantification) throws -> String { try #require(r.footerLines.first { $0.hasPrefix("absorption: ") }) }
        let rule = try PooledQuantifier.run(input, tables: Self.tables)
        #expect(try footer(rule).contains("weight mean of the elements, exSpy's rule"), "\(rule.footerLines)")
        #expect(!rule.warnings.contains { $0.contains("as a gas") })
        input.method.densityGPerCm3 = 2.7
        let near = try PooledQuantifier.run(input, tables: Self.tables)
        #expect(try footer(near).contains("density 2.7 g/cm\u{00B3} (typed)"), "\(near.footerLines)")
        input.method.densityGPerCm3 = 8
        let heavy = try PooledQuantifier.run(input, tables: Self.tables)
        #expect(try abs(mg(near) - mg(rule)) < abs(mg(heavy) - mg(rule)))
        #expect(try mg(heavy) != mg(rule))
        input.method.densityGPerCm3 = -1
        guard case .refused(let why) = try PooledQuantifier.run(input, tables: Self.tables).absorption else { Issue.record(); return }
        #expect(why.contains("density"), "\(why)")
    }

    /// An oxide on exSpy's mean density is warned about, with O and the density named, whether that is below the handbook's (MgO 3.58 g/cm^3) or above it
    /// (Fe3O4 5.17); the result says both as values (SpectroKit#172). The typed density takes the warning away and moves O the way the density moved.
    /// Mutation: "too low" back in the text, or the fields left empty - red.
    @Test(arguments: [("Mg", 1e6, 5e5, 3.58, false), ("Fe", 1e6, 1.5e5, 5.17, true)])
    func testAnOxideWithoutADensityIsWarnedAbout(_ metal: String, _ metalCounts: Double, _ oxygenCounts: Double, _ handbook: Double, _ isTooDense: Bool) throws {
        let image = try Self.image()
        let axis = image.energyAxis
        func gaussian(_ line: String, _ area: Double) throws -> [Double] {
            let e0 = try #require(XRayLines.line(line)).energy
            let sigma: Double = try #require(XRayLines.fwhm(resolutionMnKaEV: 130, atEnergy: e0)) / 2.3548200450309493
            let height: Double = area * axis.scale / (sigma * (2 * Double.pi).squareRoot())
            return (0 ..< axis.size).map { i -> Double in
                let z: Double = (axis.offset + axis.scale * Double(i) - e0) / sigma
                return height * exp(-0.5 * z * z)
            }
        }
        let main = try gaussian(metal + "_Ka", metalCounts), o = try gaussian("O_Ka", oxygenCounts)
        var m = Self.method(elements: [(metal, .quantify), ("O", .quantify)])
        m.background = .wholeRangePolynomial6; m.estimator = .leastSquares; m.lockEnergyAxis = true; m.thickness = .init(nanometres: 100, sigmaNanometres: 0)
        var input = PooledQuantificationInput(counts: zip(main, o).map { (a: Double, b: Double) -> UInt64 in UInt64((a + b + 100).rounded()) }, axis: axis, method: m, metadata: Self.veloxMetadata(from: image.metadata),
                                              regionName: metal + "O", pixelCount: 1)
        let rule = try PooledQuantifier.run(input, tables: Self.tables)
        let taken = try #require(rule.absorptionDensity)
        #expect(taken.source == .meanOfElements && taken.gases == ["O"] && taken.isDoubtful)
        #expect((taken.gPerCm3 > handbook) == isTooDense, "\(taken.gPerCm3) g/cm3, handbook \(handbook)")
        let warning = try #require(rule.warnings.first { $0.contains("with O as a gas") }, "\(rule.warnings) \(rule.footerLines)")
        #expect(warning.contains(String(format: "%.3g g/cm", taken.gPerCm3)) && warning.contains("too small or too large"), "\(warning)")
        #expect(warning.hasSuffix("Type the specimen's density"), "the EDS room looks for these words: \(warning)")
        input.method.densityGPerCm3 = handbook
        let typed = try PooledQuantifier.run(input, tables: Self.tables)
        #expect(!typed.warnings.contains { $0.contains("as a gas") }, "\(typed.warnings)")
        let used = try #require(typed.absorptionDensity)
        #expect(used.gPerCm3 == handbook && used.source == .typed && !used.isDoubtful)
        func oxygen(_ r: PooledQuantification) throws -> Double { try #require(r.rows.first { $0.element == "O" }?.atomicPercent) }
        let moved = try oxygen(typed) - oxygen(rule)
        #expect(isTooDense ? moved < 0 : moved > 1, "O by \(moved) at%")
    }

    @Test func testARunWithoutABeamEnergyOrElementsIsRefused() throws {
        let image = try Self.image()
        var meta = image.metadata; meta.beamEnergyKeV = nil           // a file that states no beam energy (the simulated GMS file now does)
        let bare = LoadedSpectrumImage(image: image.image, metadata: meta, energyAxis: image.energyAxis, scanImage: image.scanImage)
        var m = Self.method(); m.beamEnergyKeV = nil
        if let error = #expect(throws: (any Error).self, performing: { try PooledQuantifier.run(Self.input(m, image: bare), tables: Self.tables) }) {
            #expect((error as? QuantificationRefusal)?.reason.contains("beam energy") == true)
        }
        #expect(throws: (any Error).self) { try PooledQuantifier.run(Self.input(Self.method(elements: []), image: image), tables: Self.tables) }
    }

    // MARK: - Settings <-> method; the byte-stable hash

    /// The three new method fields are Optional so every earlier method keeps its bytes (and so its replay hash).
    /// Mutation: `lockEnergyAxis` made a plain Bool - the key appears in the default JSON, red.
    @Test func testNewMethodFieldsDoNotChangeTheDefaultJSON() {
        let json = QuantificationMethod().canonicalJSON
        for key in ["beamEnergyKeV", "polynomialOrder", "lockEnergyAxis"] { #expect(!json.contains(key), "\(key)") }
        var m = QuantificationMethod(); m.polynomialOrder = 4; m.lockEnergyAxis = true; m.beamEnergyKeV = 200
        #expect(QuantificationMethod.decode(m.canonicalJSON) == m)
        #expect(m.hash != QuantificationMethod().hash)
    }

    /// The sigma_k sentence is built from the set: flat or per factor, with or without a reference.
    /// Mutation: the old hard-coded "flat, 0 on the reference" restored - red.
    @Test func testTheKFooterDescribesTheSetItUsed() throws {
        let image = try Self.image()
        let computed = try PooledQuantifier.run(Self.input(Self.method(), image: image), tables: Self.tables)
        #expect(computed.footerLines.contains { $0.contains("\u{03C3}_k 20 % flat, 0 on the reference (Al)") }, "\(computed.footerLines)")
        var typed = Self.method(); typed.kFactorSource = .typed
        typed.kSource = "test"; typed.kDate = "2026-10-06"; typed.sigmaK = 0.1
        typed.typedK = [("Al", 1.0), ("Mg", 1.1), ("Si", 1.2), ("Cu", 1.9)].map { .init(element: $0.0, k: $0.1, relativeSigma: $0.0 == "Cu" ? 0.3 : nil) }
        let r = try PooledQuantifier.run(Self.input(typed, image: image), tables: Self.tables)
        let line = try #require(r.footerLines.first { $0.hasPrefix("k: test") })
        #expect(line.contains("no reference") && line.contains("Cu 30 %") && !line.contains("flat"), "\(line)")
    }
}
