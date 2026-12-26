import Foundation
import PackageManifestKit
import Testing
@testable @_spi(Internals) import ScipioKit
@testable import ScipioKitCore

struct ResolutionSkipEvaluatorTests {
    private typealias Evaluator = PackageResolver.ResolutionSkipEvaluator

    private let fileSystem = LocalFileSystem.default

    @Test("Accepts Package.resolved written for the current manifest", .temporaryDirectory)
    func acceptsUpToDatePackageResolved() throws {
        let evaluator = try makeEvaluator()
        try writePackageResolved(#"{"originHash": "64ac55f517a239e6c1c8d3210e8705806aaaf7e2b315be81ecac58da0b3842a0", "pins": [], "version": 3}"#)

        let packageResolved = try evaluator.loadUpToDatePackageResolved()

        #expect(packageResolved.originHash == "64ac55f517a239e6c1c8d3210e8705806aaaf7e2b315be81ecac58da0b3842a0")
    }

    @Test(
        "Rejects Package.resolved that is not proven to be up to date",
        .temporaryDirectory,
        arguments: [
            (nil, .packageResolvedUnavailable),
            ("{", .packageResolvedUnavailable),
            (#"{"pins": [], "version": 2}"#, .originHashMissing),
            (#"{"originHash": "outdated", "pins": [], "version": 3}"#, .originHashMismatch),
        ] as [(String?, PackageResolver.ResolutionSkipEvaluator.Rejection)]
    )
    func rejectsUnverifiablePackageResolved(
        contents: String?,
        rejection: PackageResolver.ResolutionSkipEvaluator.Rejection
    ) throws {
        let evaluator = try makeEvaluator()
        if let contents {
            try writePackageResolved(contents)
        }

        #expect(throws: rejection) {
            try evaluator.loadUpToDatePackageResolved()
        }
    }

    @Test("Rejects a root package with a version-specific manifest", .temporaryDirectory)
    func rejectsVersionSpecificManifest() throws {
        let evaluator = try makeEvaluator()
        try writePackageResolved(#"{"originHash": "64ac55f517a239e6c1c8d3210e8705806aaaf7e2b315be81ecac58da0b3842a0", "pins": [], "version": 3}"#)
        try fileSystem.writeFileContents(TemporaryDirectory.url.appending(component: "Package@swift-6.0.swift"), string: "")

        #expect(throws: Evaluator.Rejection.versionSpecificManifest("Package@swift-6.0.swift")) {
            try evaluator.loadUpToDatePackageResolved()
        }
    }

    @Test("Finds the root package among source control dependencies", .temporaryDirectory, arguments: [
        .remoteSourceControl("https://github.com/example/dependency.git"),
        .localSourceControl(URL(filePath: "/tmp/dependency")),
    ] as [PackageKind])
    func acceptsSourceControlDependency(kind: PackageKind) throws {
        let root = try ResolvedGraphFixtures.package(identity: "root", targets: [])
        let dependency = try makeDependency(kind: kind)

        let rootPackage = try makeEvaluator().rootPackage(in: [dependency, root])

        #expect(rootPackage.id == root.id)
    }

    @Test("Rejects dependencies that need their contents", .temporaryDirectory, arguments: [
        (.fileSystem(URL(filePath: "/tmp/dependency")), .localPackage("dependency")),
        (.registry("example.dependency"), .registryPackage("dependency")),
    ] as [(PackageKind, PackageResolver.ResolutionSkipEvaluator.Rejection)])
    func rejectsUnsupportedDependency(
        kind: PackageKind,
        rejection: PackageResolver.ResolutionSkipEvaluator.Rejection
    ) throws {
        let evaluator = try makeEvaluator()
        let root = try ResolvedGraphFixtures.package(identity: "root", targets: [])
        let dependency = try makeDependency(kind: kind)

        #expect(throws: rejection) {
            try evaluator.rootPackage(in: [root, dependency])
        }
    }

    @Test("Rejects a cache without the current root package", .temporaryDirectory)
    func rejectsMissingRootPackage() throws {
        let evaluator = try makeEvaluator()
        let other = try ResolvedGraphFixtures.package(identity: "other", targets: [])

        #expect(throws: Evaluator.Rejection.snapshotUnavailable) {
            try evaluator.rootPackage(in: [other])
        }
    }

    /// The origin hash in the tests is the SHA-256 of the Package.swift written here.
    private func makeEvaluator() throws -> Evaluator {
        let directory = TemporaryDirectory.url
        try fileSystem.writeFileContents(directory.appending(component: "Package.swift"), string: "// swift-tools-version: 6.0\n")
        return try Evaluator(
            packageDirectory: directory,
            rootManifest: ResolvedGraphFixtures.manifest(identity: "root"),
            fileSystem: fileSystem,
            resolveExecutor: .init(fileSystem: fileSystem, executor: ProcessExecutor())
        )
    }

    private func writePackageResolved(_ contents: String) throws {
        try fileSystem.writeFileContents(TemporaryDirectory.url.appending(component: "Package.resolved"), string: contents)
    }

    private func makeDependency(kind: PackageKind) throws -> ResolvedPackage {
        var package = try ResolvedGraphFixtures.package(identity: "dependency", targets: [])
        package.resolvedPackageKind = kind
        return package
    }
}
