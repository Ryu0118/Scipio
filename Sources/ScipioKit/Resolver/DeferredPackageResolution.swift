import Foundation
import ScipioKitCore

/// Runs the `swift package resolve` that was skipped, at most once, when a build turns out to need the packages.
actor DeferredPackageResolution {
    enum Error: LocalizedError {
        case pinsChanged

        var errorDescription: String? {
            switch self {
            case .pinsChanged:
                "Resolving packages changed Package.resolved, so the cached resolution is outdated. Please run the command again."
            }
        }
    }

    private let packageDirectory: URL
    private let expectedPins: Set<Pin>
    private let resolveExecutor: PackageResolver.PackageResolveExecutor
    private var task: Task<Void, any Swift.Error>?

    init(
        packageDirectory: URL,
        expectedPins: [Pin],
        resolveExecutor: PackageResolver.PackageResolveExecutor
    ) {
        self.packageDirectory = packageDirectory
        self.expectedPins = Set(expectedPins)
        self.resolveExecutor = resolveExecutor
    }

    func ensureResolved() async throws {
        // Store the task before the first suspension so that concurrent callers share one resolution.
        let task = self.task ?? Task { [packageDirectory, expectedPins, resolveExecutor] in
            logger.info("🔁 Some artifacts are not cached. Resolving Dependencies...")
            let packageResolved = try await resolveExecutor.execute(packageDirectory: packageDirectory)
            guard Set(packageResolved?.pins ?? []) == expectedPins else {
                throw Error.pinsChanged
            }
        }
        self.task = task
        try await task.value
    }
}
