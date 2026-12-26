import CacheStorage
import Foundation
import PackageManifestKit
import Testing
@testable @_spi(Internals) import ScipioKit
@testable import ScipioKitCore

@Suite
struct ResolutionSkipTests {
    private let fileSystem = LocalFileSystem.default

    @Test("Uses the cache without resolving, then resolves once on demand", .temporaryDirectory)
    func skipsAndDefersResolution() async throws {
        let fixture = try await ResolutionSkipFixture.make()
        let (resolved, firstExecutor) = try await fixture.loadPackage()
        #expect(await firstExecutor.count(of: "resolve") == 1)

        try fixture.removeBuildDirectory()
        let (skipped, executor) = try await fixture.loadPackage()

        #expect(await executor.count(of: "resolve") == 0)
        #expect(await executor.count(of: "show-dependencies") == 0)
        #expect(skipped.graph.rootPackage == resolved.graph.rootPackage)
        #expect(skipped.graph.allPackages == resolved.graph.allPackages)
        #expect(skipped.graph.allModules == resolved.graph.allModules)
        #expect(!fileSystem.exists(fixture.checkoutsDirectory))

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask { try await skipped.ensureResolved() }
            }
            try await group.waitForAll()
        }
        #expect(await executor.count(of: "resolve") == 1)
        #expect(fileSystem.exists(fixture.checkoutsDirectory))
    }

    @Test("Does not resolve again if packages are already resolved", .temporaryDirectory)
    func ensureResolvedIsNoOpAfterResolution() async throws {
        let (package, executor) = try await ResolutionSkipFixture.make().loadPackage()
        try await package.ensureResolved()
        #expect(await executor.count(of: "resolve") == 1)
    }

    @Test("Never skips when disabled or in the create mode", .temporaryDirectory)
    func resolvesUnlessRequestedInPrepareMode() async throws {
        let fixture = try await ResolutionSkipFixture.make()
        _ = try await fixture.loadPackage()

        let (_, disabled) = try await fixture.loadPackage(skipsResolution: false)
        #expect(await disabled.count(of: "resolve") == 1)
        let (_, create) = try await fixture.loadPackage(mode: .createPackage)
        #expect(await create.count(of: "resolve") == 1)
    }

    @Test("Replaces a cache written for another location", .temporaryDirectory)
    func replacesCacheOfMovedRoot() async throws {
        let original = try await ResolutionSkipFixture.make()
        _ = try await original.loadPackage()
        let moved = try original.copyingRoot(to: "MovedRoot")

        let (_, first) = try await moved.loadPackage()
        #expect(await first.count(of: "resolve") == 1)
        let (_, second) = try await moved.loadPackage()
        #expect(await second.count(of: "resolve") == 0)
    }

    @Test("Resolves again when the root manifest changes", .temporaryDirectory)
    func resolvesAfterManifestChange() async throws {
        let fixture = try await ResolutionSkipFixture.make()
        _ = try await fixture.loadPackage()
        let manifestURL = fixture.rootDirectory.appending(component: "Package.swift")
        try fileSystem.writeFileContents(manifestURL, data: fileSystem.readFileContents(manifestURL) + Data("// changed\n".utf8))

        let (_, executor) = try await fixture.loadPackage()
        #expect(await executor.count(of: "resolve") == 1)
    }

    @Test("Rejects inputs that cannot prove Package.resolved is up to date", .temporaryDirectory)
    func rejectsUnverifiablePackageResolved() async throws {
        let fixture = try await ResolutionSkipFixture.make()
        let (package, _) = try await fixture.loadPackage()
        let evaluator = fixture.makeEvaluator(rootManifest: package.manifest)
        let resolvedURL = fixture.rootDirectory.appending(component: "Package.resolved")
        let versionedURL = fixture.rootDirectory.appending(component: "Package@swift-6.0.swift")
        let contents = try fileSystem.readFileContents(resolvedURL)
        _ = try evaluator.loadUpToDatePackageResolved()

        try fileSystem.writeFileContents(versionedURL, data: Data())
        #expect(throws: PackageResolver.ResolutionSkipEvaluator.Rejection.versionSpecificManifest("Package@swift-6.0.swift")) {
            try evaluator.loadUpToDatePackageResolved()
        }
        try fileSystem.removeFileTree(versionedURL)

        var json = try #require(JSONSerialization.jsonObject(with: contents) as? [String: Any])
        json["originHash"] = "outdated"
        try fileSystem.writeFileContents(resolvedURL, data: JSONSerialization.data(withJSONObject: json))
        #expect(throws: PackageResolver.ResolutionSkipEvaluator.Rejection.originHashMismatch) {
            try evaluator.loadUpToDatePackageResolved()
        }
        json["originHash"] = nil
        try fileSystem.writeFileContents(resolvedURL, data: JSONSerialization.data(withJSONObject: json))
        #expect(throws: PackageResolver.ResolutionSkipEvaluator.Rejection.originHashMissing) {
            try evaluator.loadUpToDatePackageResolved()
        }
        try fileSystem.removeFileTree(resolvedURL)
        #expect(throws: PackageResolver.ResolutionSkipEvaluator.Rejection.packageResolvedUnavailable) {
            try evaluator.loadUpToDatePackageResolved()
        }
    }

    @Test("Rejects packages that need their contents", .temporaryDirectory)
    func rejectsUnsupportedPackages() async throws {
        let fixture = try await ResolutionSkipFixture.make()
        let (package, _) = try await fixture.loadPackage()
        let evaluator = fixture.makeEvaluator(rootManifest: package.manifest)
        let root = package.graph.rootPackage
        var dependency = try #require(package.graph.allPackages.values.first { $0.id != root.id })
        let identity = dependency.id.packageIdentity
        #expect(try evaluator.rootPackage(in: [dependency, root]) == root)

        #expect(throws: PackageResolver.ResolutionSkipEvaluator.Rejection.rootPackageMismatch) {
            try evaluator.rootPackage(in: [dependency])
        }
        dependency.resolvedPackageKind = .fileSystem(fixture.rootDirectory)
        #expect(throws: PackageResolver.ResolutionSkipEvaluator.Rejection.localPackage(identity)) {
            try evaluator.rootPackage(in: [root, dependency])
        }
        dependency.resolvedPackageKind = .registry(identity)
        #expect(throws: PackageResolver.ResolutionSkipEvaluator.Rejection.registryPackage(identity)) {
            try evaluator.rootPackage(in: [root, dependency])
        }
    }

    @Test("Fails if the deferred resolution changes pins", .temporaryDirectory)
    func rejectsChangedPins() async throws {
        let fixture = try await ResolutionSkipFixture.make()
        _ = try await fixture.loadPackage()
        let resolution = DeferredPackageResolution(
            packageDirectory: fixture.rootDirectory,
            expectedPins: [],
            resolveExecutor: .init(fileSystem: fileSystem, executor: RecordingExecutor())
        )
        await #expect(throws: DeferredPackageResolution.Error.pinsChanged) {
            try await resolution.ensureResolved()
        }
    }

    @Test("Resolves only if a framework is missing from the cache", .temporaryDirectory, arguments: [false, true])
    func producerResolvesOnlyOnCacheMiss(isSomeBinaryCached: Bool) async throws {
        let fixture = try await ResolutionSkipFixture.make()
        _ = try await fixture.loadPackage()
        try fixture.removeBuildDirectory()
        let (package, executor) = try await fixture.loadPackage()
        let output = TemporaryDirectory.url.appending(component: "output")
        let storage = NamedFrameworkStorage(names: isSomeBinaryCached ? ["First", "SomeBinary"] : ["First"])

        try await FrameworkProducer(
            descriptionPackage: package,
            buildOptions: makeBuildOptions(),
            buildOptionsMatrix: [:],
            cachePolicies: [.init(storage: storage, actors: [.consumer])],
            overwrite: false,
            outputDir: output
        ).produce()

        #expect(await executor.count(of: "resolve") == (isSomeBinaryCached ? 0 : 1))
        #expect(fileSystem.exists(output.appending(component: "First.xcframework")))
        #expect(fileSystem.exists(output.appending(component: "SomeBinary.xcframework")))
    }

    @Test("Resolves before building a macro", .temporaryDirectory)
    func macroProducerResolvesBeforeBuild() async throws {
        let fixture = try await ResolutionSkipFixture.make(includesMacro: true)
        _ = try await fixture.loadPackage()
        try fixture.removeBuildDirectory()
        let (package, executor) = try await fixture.loadPackage()
        let plan = try MacroBuildPlan(graph: package.resolveBuildProductDependencyGraph(), buildOptions: makeBuildOptions())
        let checkouts = fixture.checkoutsDirectory
        let buildExecutor = StubbableExecutor { arguments in
            guard arguments.contains("build") else {
                return StubbableExecutorResult(arguments: arguments, success: "stub")
            }
            #expect(LocalFileSystem.default.exists(checkouts))
            throw BuildStopped()
        }
        let producer = MacroPluginProducer(
            package: package,
            outputDirectory: TemporaryDirectory.url.appending(component: "macros"),
            destinationSDK: .macOS,
            policies: [],
            executor: buildExecutor
        )
        let plugins = try await producer.planPlugins(plan)
        #expect(await executor.count(of: "resolve") == 0)

        await #expect(throws: BuildStopped.self) { try await producer.produce(plan, plugins: plugins) }
        #expect(await executor.count(of: "resolve") == 1)
    }

    private func makeBuildOptions() -> BuildOptions {
        BuildOptions(
            buildConfiguration: .release,
            isDebugSymbolsEmbedded: false,
            frameworkType: .dynamic,
            sdks: [.macOS],
            extraFlags: nil,
            extraBuildParameters: nil,
            enableLibraryEvolution: false,
            keepPublicHeadersStructure: false,
            customFrameworkModuleMapContents: nil,
            stripStaticDWARFSymbols: false
        )
    }
}

private struct BuildStopped: Error {}

/// A root package which depends on a tagged local repository, so that SwiftPM resolves it without network access.
private struct ResolutionSkipFixture {
    let rootDirectory: URL
    let cacheDirectory: URL

    var checkoutsDirectory: URL { rootDirectory.appending(components: ".build", "checkouts") }

    static func make(includesMacro: Bool = false) async throws -> Self {
        let fileSystem = LocalFileSystem.default
        let directory = TemporaryDirectory.url
        let library = directory.appending(component: "Library")
        let root = directory.appending(component: "Root")
        let binary = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(components: "Resources", "Fixtures", "BinaryPackage", "SomeBinary.zip")

        try fileSystem.createDirectory(library, recursive: true)
        var targets = ["First", "SomeBinary"].map { #".binaryTarget(name: "\#($0)", path: "\#($0).zip")"# }
        for name in ["First", "SomeBinary"] {
            try fileSystem.copy(from: binary, to: library.appending(component: "\(name).zip"))
        }
        var productTargets = ["First", "SomeBinary"]
        if includesMacro {
            targets += [#".macro(name: "Plugin")"#, #".target(name: "UsesMacro", dependencies: ["Plugin"])"#]
            productTargets.append("UsesMacro")
            try write("@main struct Plugin { static func main() {} }", to: library.appending(components: "Sources", "Plugin", "Plugin.swift"))
            try write("public struct UsesMacro {}", to: library.appending(components: "Sources", "UsesMacro", "UsesMacro.swift"))
        }
        try write("""
        // swift-tools-version: 6.0
        import PackageDescription
        import CompilerPluginSupport
        let package = Package(
            name: "Library",
            platforms: [.macOS(.v13)],
            products: [.library(name: "Library", targets: \(productTargets))],
            targets: [\(targets.joined(separator: ", "))]
        )
        """, to: library.appending(component: "Package.swift"))
        try await commitAndTag(library)

        try write("", to: root.appending(components: "Sources", "Root", "Root.swift"))
        try write("""
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(
            name: "Root",
            platforms: [.macOS(.v13)],
            dependencies: [.package(url: "\(library.absoluteString)", exact: "1.0.0")],
            targets: [.target(name: "Root", dependencies: [.product(name: "Library", package: "Library")])]
        )
        """, to: root.appending(component: "Package.swift"))
        return Self(rootDirectory: root, cacheDirectory: directory.appending(component: "ResolvedPackages"))
    }

    func loadPackage(
        mode: Runner.Mode = .prepareDependencies,
        skipsResolution: Bool = true
    ) async throws -> (DescriptionPackage, RecordingExecutor) {
        let executor = RecordingExecutor()
        let package = try await DescriptionPackage(
            packageDirectory: rootDirectory,
            mode: mode,
            resolvedPackagesCachePolicies: [.localDisk(baseURL: cacheDirectory)],
            onlyUseVersionsFromResolvedFile: false,
            skipsResolutionIfPossible: skipsResolution,
            executor: executor
        )
        return (package, executor)
    }

    func makeEvaluator(rootManifest: Manifest) -> PackageResolver.ResolutionSkipEvaluator {
        .init(packageDirectory: rootDirectory, rootManifest: rootManifest, fileSystem: LocalFileSystem.default)
    }

    func removeBuildDirectory() throws {
        try LocalFileSystem.default.removeFileTree(rootDirectory.appending(component: ".build"))
    }

    func copyingRoot(to name: String) throws -> Self {
        let destination = rootDirectory.deletingLastPathComponent().appending(component: name)
        try removeBuildDirectory()
        try LocalFileSystem.default.copy(from: rootDirectory, to: destination)
        return Self(rootDirectory: destination, cacheDirectory: cacheDirectory)
    }

    private static func write(_ contents: String, to url: URL) throws {
        try LocalFileSystem.default.createDirectory(url.deletingLastPathComponent(), recursive: true)
        try LocalFileSystem.default.writeFileContents(url, data: Data(contents.utf8))
    }

    private static func commitAndTag(_ directory: URL) async throws {
        let git = ["/usr/bin/xcrun", "git", "-C", directory.path(percentEncoded: false)]
        let user = ["-c", "user.name=Scipio Tests", "-c", "user.email=scipio@example.com"]
        for command in [["init"], ["add", "."], user + ["commit", "-m", "Initial commit"], ["tag", "1.0.0"]] {
            try await ProcessExecutor().execute(git + command)
        }
    }
}

/// Runs real commands and records them.
private actor RecordingExecutor: Executor {
    private let base = ProcessExecutor(errorDecoder: StandardOutputDecoder())
    private var commands: [[String]] = []

    func execute(_ arguments: [String], environment: [String: String]?) async throws -> any ExecutorResult {
        commands.append(arguments)
        return try await base.execute(arguments, environment: environment)
    }

    func count(of subcommand: String) -> Int {
        commands.count { $0.contains(subcommand) }
    }
}

/// Finds frameworks by name, because the cache key of a local repository contains the location of its checkout.
private struct NamedFrameworkStorage: FrameworkCacheStorage {
    let names: Set<String>
    let displayName = "NamedFrameworkStorage"
    let parallelNumber: Int? = 1

    func existsValidCache(for cacheKey: some CacheKey) async throws -> Bool {
        names.contains(cacheKey.targetName)
    }

    func fetchArtifacts(for cacheKey: some CacheKey, to destinationDir: URL) async throws {
        let framework = destinationDir.appending(component: "\(cacheKey.targetName).xcframework")
        try LocalFileSystem.default.createDirectory(framework, recursive: true)
    }

    func cacheFramework(_ frameworkPath: URL, for cacheKey: some CacheKey) async throws {}
}
