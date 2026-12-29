import Foundation
import Testing

/// The CI script runs on the Mac: `Process` does not exist on iPad, where the test shows as skipped with the reason.
struct CIScriptTests {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func run(_ shell: String, script: String, in directory: URL) throws -> Int32 {
        #if os(macOS) || os(Linux)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-e", "-c", script]
        process.currentDirectoryURL = directory
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
        #else
        throw CocoaError(.featureUnsupported)
        #endif
    }

    #if os(macOS) || os(Linux)
    private static let canStartPrograms = true
    #else
    private static let canStartPrograms = false
    #endif

    @Test(.enabled(if: canStartPrograms, "the CI script runs on the Mac; an iPad cannot start a program"))
    func testConsumerTargetInventorySurvivesAbsentBuildDirectories() throws {
        let source = try String(contentsOf: root.appendingPathComponent("tools/consumer-check/run.sh"), encoding: .utf8)
        let start = try #require(source.range(of: "built=$("))
        let end = try #require(source.range(of: "print \"consumer-check: targets built:", range: start.upperBound..<source.endIndex))
        let inventory = String(source[start.lowerBound..<end.lowerBound])
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        #expect(try run("/bin/zsh", script: "set -uo pipefail\n" + inventory, in: temp) == 0)
        // Also exercise one existing backend directory; missing SwiftPM directories must not discard its inventory.
        try FileManager.default.createDirectory(at: temp.appendingPathComponent(".build/out/Intermediates.noindex/A/B/SpectroCore.build"), withIntermediateDirectories: true)
        #expect(try run("/bin/zsh", script: "set -uo pipefail\n" + inventory + "[[ $built == *SpectroCore* ]]", in: temp) == 0)
    }
}
