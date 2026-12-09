import Foundation
import Testing
@testable @_spi(Internals) import ScipioKit
@testable import ScipioKitCore

struct XCBuildExecutorTests {
    /// Creates a fake xcbuild that prints `output` to stdout and exits with `exitCode`.
    private func makeFakeXCBuild(output: String, exitCode: Int32) throws -> URL {
        let scriptURL = TemporaryDirectory.url.appending(component: "fake-xcbuild")
        let outputURL = TemporaryDirectory.url.appending(component: "fake-xcbuild-output")
        try Data(output.utf8).write(to: outputURL)
        let script = """
        #!/bin/sh
        cat '\(outputURL.path(percentEncoded: false))'
        exit \(exitCode)
        """
        try Data(script.utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path(percentEncoded: false))
        return scriptURL
    }

    private func build(with xcbuildPath: URL) async throws {
        let directory = TemporaryDirectory.url
        try await XCBuildExecutor(xcbuildPath: xcbuildPath).build(
            pifPath: directory.appending(component: "manifest.pif"),
            configuration: .release,
            derivedDataPath: directory.appending(component: "DerivedData"),
            buildParametersPath: directory.appending(component: "build-parameters.json"),
            target: try ResolvedGraphFixtures.resolvedModule(name: "MyTarget")
        )
    }

    @Test(.temporaryDirectory)
    func reportsPlainTextFailureOutput() async throws {
        // swbuild prints workspace loading errors as plain text without a trailing newline.
        let message = "The workspace contains multiple targets with the same GUID 'PACKAGE-PRODUCT:Foo@11'"
        let xcbuildPath = try makeFakeXCBuild(output: message, exitCode: 1)

        let error = await #expect(throws: ProcessExecutorError.self) {
            try await build(with: xcbuildPath)
        }

        guard case .terminated(let errorOutput) = error else {
            Issue.record("Unexpected error: \(String(describing: error))")
            return
        }
        #expect(errorOutput?.contains(message) == true)
    }

    @Test(.temporaryDirectory)
    func reportsDiagnosticsOfJSONMessages() async throws {
        let output = """
        {"kind":"buildDiagnostic","message":"something went wrong"}
        {"kind":"buildCompleted","result":"failed"}

        """
        let xcbuildPath = try makeFakeXCBuild(output: output, exitCode: 1)

        let error = await #expect(throws: ProcessExecutorError.self) {
            try await build(with: xcbuildPath)
        }

        guard case .terminated(let errorOutput) = error else {
            Issue.record("Unexpected error: \(String(describing: error))")
            return
        }
        #expect(errorOutput?.contains("something went wrong") == true)
        #expect(errorOutput?.contains("build failed") == true)
        #expect(errorOutput?.contains("\"kind\"") == false)
    }
}
