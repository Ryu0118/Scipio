import Foundation
import Testing
@testable import ScipioKit
@testable import ScipioKitCore

struct ProductOwnershipTests {
    @Test func resolvesProvidersOfSameNamedProductsPerDependingPackage() throws {
        let upstreamID = ResolvedGraphFixtures.packageID("swift-issue-reporting")
        let shimID = ResolvedGraphFixtures.packageID("xctest-dynamic-overlay")
        let clientID = ResolvedGraphFixtures.packageID("swift-sharing")

        let upstreamModule = try ResolvedGraphFixtures.resolvedModule(name: "IssueReporting", packageID: upstreamID)
        let upstreamProduct = try ResolvedGraphFixtures.resolvedProduct(
            name: "IssueReporting", modules: [upstreamModule], packageID: upstreamID
        )
        let shimModule = try ResolvedGraphFixtures.resolvedModule(
            name: "_IssueReporting", packageID: shimID, dependencies: [.product(upstreamProduct, conditions: [])]
        )
        let shimProduct = try ResolvedGraphFixtures.resolvedProduct(
            name: "IssueReporting", modules: [shimModule], packageID: shimID
        )
        let clientModule = try ResolvedGraphFixtures.resolvedModule(
            name: "Sharing", packageID: clientID, dependencies: [.product(shimProduct, conditions: [])]
        )

        let ownership = ProductOwnership(modules: [upstreamModule, shimModule, clientModule])

        #expect(ownership.packageIdentityOfModule == [
            "IssueReporting": "swift-issue-reporting",
            "_IssueReporting": "xctest-dynamic-overlay",
            "Sharing": "swift-sharing",
        ])
        #expect(ownership.productProviders == [
            "xctest-dynamic-overlay": ["IssueReporting": "swift-issue-reporting"],
            "swift-sharing": ["IssueReporting": "xctest-dynamic-overlay"],
        ])
    }

    @Test func omitsProductsProvidedBySeveralPackagesToTheSamePackage() throws {
        let firstID = ResolvedGraphFixtures.packageID("first")
        let secondID = ResolvedGraphFixtures.packageID("second")
        let rootID = ResolvedGraphFixtures.packageID("root")

        let firstProduct = try ResolvedGraphFixtures.resolvedProduct(
            name: "Foo",
            modules: [ResolvedGraphFixtures.resolvedModule(name: "FirstFoo", packageID: firstID)],
            packageID: firstID
        )
        let secondProduct = try ResolvedGraphFixtures.resolvedProduct(
            name: "Foo",
            modules: [ResolvedGraphFixtures.resolvedModule(name: "SecondFoo", packageID: secondID)],
            packageID: secondID
        )
        let barProduct = try ResolvedGraphFixtures.resolvedProduct(
            name: "Bar",
            modules: [ResolvedGraphFixtures.resolvedModule(name: "Bar", packageID: firstID)],
            packageID: firstID
        )
        let usesFirst = try ResolvedGraphFixtures.resolvedModule(
            name: "UsesFirst", packageID: rootID,
            dependencies: [.product(firstProduct, conditions: []), .product(barProduct, conditions: [])]
        )
        let usesSecond = try ResolvedGraphFixtures.resolvedModule(
            name: "UsesSecond", packageID: rootID, dependencies: [.product(secondProduct, conditions: [])]
        )

        // Check both orders: the result must not depend on the iteration order of the modules.
        for modules in [[usesFirst, usesSecond], [usesSecond, usesFirst]] {
            let ownership = ProductOwnership(modules: modules)
            #expect(ownership.productProviders == ["root": ["Bar": "first"]])
        }
    }
}
