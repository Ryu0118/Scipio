import CryptoKit
import Foundation
import PackageManifestKit
import ScipioKitCore

extension PackageResolver {
    /// Decides whether a cached resolution can be used without running `swift package resolve`.
    struct ResolutionSkipEvaluator {
        enum Rejection: Error, Equatable, CustomStringConvertible {
            case packageResolvedUnavailable
            case originHashMissing
            case versionSpecificManifest(String)
            case originHashMismatch
            case snapshotUnavailable
            case rootPackageMismatch
            case localPackage(String)
            case registryPackage(String)

            var description: String {
                switch self {
                case .packageResolvedUnavailable:
                    "Package.resolved is missing or unreadable"
                case .originHashMissing:
                    "Package.resolved has no originHash, which requires swift-tools-version 6.0 or later"
                case .versionSpecificManifest(let name):
                    "the version-specific manifest \(name) is not supported"
                case .originHashMismatch:
                    "Package.swift has changed since Package.resolved was written"
                case .snapshotUnavailable:
                    "no valid resolved packages cache is available"
                case .rootPackageMismatch:
                    "the resolved packages cache was written for a different root manifest or location"
                case .localPackage(let identity):
                    "changes in the local package \(identity) cannot be detected"
                case .registryPackage(let identity):
                    "the registry package \(identity) is not supported"
                }
            }
        }

        let packageDirectory: URL
        let rootManifest: Manifest
        let fileSystem: any FileSystem

        /// Loads Package.resolved after checking that it still describes the current root manifest.
        func loadUpToDatePackageResolved() throws -> PackageResolved {
            guard let data = try? fileSystem.readFileContents(packageDirectory.appending(component: "Package.resolved")),
                  let packageResolved = try? JSONDecoder().decode(PackageResolved.self, from: data) else {
                throw Rejection.packageResolvedUnavailable
            }
            guard let originHash = packageResolved.originHash else {
                throw Rejection.originHashMissing
            }
            // SwiftPM hashes the manifest selected for the current toolchain, which can be one of these.
            let entries = try fileSystem.getDirectoryContents(packageDirectory)
            if let name = entries.first(where: { $0.hasPrefix("Package@swift-") && $0.hasSuffix(".swift") }) {
                throw Rejection.versionSpecificManifest(name)
            }
            // SwiftPM defines the origin hash as the SHA-256 of the root manifest contents.
            let manifestContents = try fileSystem.readFileContents(packageDirectory.appending(component: "Package.swift"))
            let manifestHash = SHA256.hash(data: manifestContents).map { String(format: "%02x", $0) }.joined()
            guard manifestHash == originHash else {
                throw Rejection.originHashMismatch
            }
            return packageResolved
        }

        /// Returns the root package if every restored package can be used without its checkout.
        func rootPackage(in packages: some Collection<ResolvedPackage>) throws -> ResolvedPackage {
            // The manifest carries the root location, and its evaluated contents can depend on the environment.
            guard let rootPackage = packages.first(where: { $0.manifest == rootManifest }) else {
                throw Rejection.rootPackageMismatch
            }
            for package in packages where package.id != rootPackage.id {
                switch package.resolvedPackageKind {
                case .root, .fileSystem:
                    throw Rejection.localPackage(package.id.packageIdentity)
                case .registry:
                    // The cache key needs the metadata file inside the downloaded package.
                    throw Rejection.registryPackage(package.id.packageIdentity)
                case .localSourceControl, .remoteSourceControl:
                    continue
                }
            }
            return rootPackage
        }
    }
}
