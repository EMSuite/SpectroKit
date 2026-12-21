//
//  MethodTests.swift
//  The quantification method as a byte-stable value with a hash,
//  and the replay step "quantification" with its input edges and its rewind. Each test names the mutation it
//  catches; each was broken once.
//
import Foundation
import Testing
import SpectroEDX

@MainActor
struct QuantificationMethodTests {

    private func richMethod() -> QuantificationMethod {
        var m = QuantificationMethod()
        m.estimator = .poissonMaximumLikelihood
        m.background = .wholeRangePolynomial6
        m.elements = [
            .init(symbol: "Mg", role: .quantify, isManual: true),
            .init(symbol: "Si", role: .quantify, isManual: false),
            .init(symbol: "Cu", role: .fitOnly, isManual: false),
        ]
        m.kFactorSource = .typed
        m.kSource = "Williams & Carter, table 4"
        m.kDate = "2026-10-06"
        m.kReference = "Si"
        m.typedK = [.init(element: "Mg", k: 1.12, relativeSigma: 0.1), .init(element: "Si", k: 1)]
        m.absorptionCorrection = false
        m.thickness = .init(nanometres: 55, sigmaNanometres: 5)
        return m
    }

    /// P1: encode -> decode -> encode is byte-identical, equal methods hash equal, and any one field moves the hash.
    /// Mutations: drop `.sortedKeys` (key order is unspecified, red on repeated encodes in one process is not
    /// guaranteed - the hash-sensitivity half catches the next one); hash `estimator` out of the JSON (drop it
    /// from CodingKeys by making it computed) - the field loop goes red.
    @Test func testRoundTripIsByteIdenticalAndTheHashSeesEveryField() throws {
        let m = richMethod()
        let json = m.canonicalJSON
        let back = try #require(QuantificationMethod.decode(json))
        #expect(back == m)
        #expect(back.canonicalJSON == json)
        #expect(back.hash == m.hash)
        #expect(m.hash.count == 64)
        #expect(json.hasPrefix("{\"absorptionCorrection\":false"), "sorted keys: \(json.prefix(40))")

        var seen: Set<String> = [m.hash]
        let edits: [(String, (inout QuantificationMethod) -> Void)] = [
            ("estimator", { $0.estimator = .leastSquares }),
            ("background", { $0.background = .empiricalWithAlEdge }),
            ("element role", { $0.elements[2].role = .off }),
            ("k source text", { $0.kSource += "." }),
            ("typed k", { $0.typedK[0].k = 1.13 }),
            ("sigma_k", { $0.sigmaK = 0.25 }),
            ("absorption", { $0.absorptionCorrection = true }),
            ("thickness", { $0.thickness?.sigmaNanometres = 6 }),
            ("no thickness", { $0.thickness = nil }),
        ]
        for (name, edit) in edits {
            var e = m
            edit(&e)
            #expect(seen.insert(e.hash).inserted, "\(name) did not change the hash")
        }
    }

    /// The default method's hash is pinned: a silent change to a default or to the encoding moves it.
    /// (Recorded from the first run, not predicted - see the lane report.)
    /// Mutation: change any default (e.g. `sigmaK = 0.2` -> `0.3`) — red.
    @Test func testTheDefaultMethodHashIsPinned() {
        #expect(QuantificationMethod().hash == "c979f4462a1a763e24b8d31e8bb8664067d203cc90de0f4622983b045122239c")
    }

    /// A method this build cannot read is refused, never read as another one.
    /// Mutation: drop the `version <= currentVersion` guard in `decode` — red.
    @Test func testANewerVersionAndGarbageAreRefused() {
        var future = QuantificationMethod()
        future.version = QuantificationMethod.currentVersion + 1
        #expect(QuantificationMethod.decode(future.canonicalJSON) == nil)
        #expect(QuantificationMethod.decode("{not json") == nil)
        for v in [0, -1] {
            var old = QuantificationMethod(); old.version = v
            #expect(QuantificationMethod.decode(old.canonicalJSON) == nil, "version \(v)")
        }
    }

    /// A typed k needs a source, a date and a k for every quantified element, and builds lane K's set with the
    /// reference's sigma at 0 (WP3 flag 5).
    /// Mutations: drop the source check in `isComplete`; give the reference the default sigma — red.
    @Test func testATypedKNeedsItsSourceAndBuildsTheSet() throws {
        var m = richMethod()
        #expect(m.isComplete)
        let set = try #require(m.typedKFactorSet())
        #expect(set.kind == .typed)
        #expect(set.k("Mg") == 1.12)
        #expect(set.relSigma("Mg") == 0.1)
        #expect(set.relSigma("Si") == 0, "the reference element carries no sigma")
        #expect(set.source == "Williams & Carter, table 4")
        m.kSource = "  "
        #expect(!m.isComplete)
        #expect(m.typedKFactorSet() == nil, "no source, no k")
        m.kSource = "x"; m.typedK.removeFirst()
        #expect(!m.isComplete, "Mg is quantified and has no k")
        #expect(QuantificationMethod().typedKFactorSet() == nil, "computed k is not a typed set")
    }

    /// A computed choice records the table identity, not the run date, so identical choices hash identically.
    /// Mutation: `useComputedK` stamping `Date()` into `kDate` — red.
    @Test func testAComputedKRecordsTheTableIdentityNotTheDay() {
        var a = QuantificationMethod(), b = QuantificationMethod()
        a.useComputedK(sourceDescription: "computed: Bote-Salvat; omega: Krause 1979; epsilon: EPQ SDD")
        b.useComputedK(sourceDescription: "computed: Bote-Salvat; omega: Krause 1979; epsilon: EPQ SDD")
        #expect(a.kDate == QuantificationMethod.computedKTableIdentity)
        #expect(a.hash == b.hash)
        #expect(!a.kDate.contains("2026"), "no run date")
    }
}
