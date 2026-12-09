import Foundation
import Testing
@testable import PIFKit

/// `dump-pif --build-system xcode` keys product GUIDs by product name only, so two packages vending
/// a product with the same name (e.g. `IssueReporting` from both swift-issue-reporting and the
/// xctest-dynamic-overlay shim that re-vends it) produce duplicate target GUIDs, which swbuild rejects.
struct DuplicateProductGUIDTests {
    /// - `Upstream` vends product `Foo` from module `Foo`.
    /// - `Shim` vends product `Foo` from module `_Foo`, which depends on `Upstream`'s `Foo`.
    /// - `Client` depends on `Shim`'s `Foo`; `Other` depends on `Upstream`'s `Foo`.
    private static let input = """
    [
      {"type":"workspace","contents":{"guid":"workspace"}},
      {"type":"project","contents":{"guid":"PACKAGE:upstream@11","targets":["up-product","up-module"]}},
      {"type":"target","signature":"up-product","contents":{"name":"Foo_1_PackageProduct","guid":"PACKAGE-PRODUCT:Foo@11",
        "dependencies":[{"guid":"PACKAGE-TARGET:Foo@11"}],
        "frameworksBuildPhase":{"buildFiles":[{"targetReference":"PACKAGE-TARGET:Foo@11"}]}}},
      {"type":"target","signature":"up-module","contents":{"name":"Foo","guid":"PACKAGE-TARGET:Foo@11"}},
      {"type":"project","contents":{"guid":"PACKAGE:shim@11","targets":["shim-product","shim-module"]}},
      {"type":"target","signature":"shim-product","contents":{"name":"Foo_1_PackageProduct","guid":"PACKAGE-PRODUCT:Foo@11",
        "dependencies":[{"guid":"PACKAGE-PRODUCT:Foo@11"},{"guid":"PACKAGE-TARGET:_Foo@11"}],
        "frameworksBuildPhase":{"buildFiles":[{"targetReference":"PACKAGE-PRODUCT:Foo@11"},{"targetReference":"PACKAGE-TARGET:_Foo@11"}]}}},
      {"type":"target","signature":"shim-module","contents":{"name":"_Foo","guid":"PACKAGE-TARGET:_Foo@11",
        "dependencies":[{"guid":"PACKAGE-PRODUCT:Foo@11"}]}},
      {"type":"project","contents":{"guid":"PACKAGE:client@11","targets":["client-module"]}},
      {"type":"target","signature":"client-module","contents":{"name":"Client","guid":"PACKAGE-TARGET:Client@11",
        "dependencies":[{"guid":"PACKAGE-PRODUCT:Foo@11"}],
        "buildPhases":[{"buildFiles":[{"targetReference":"PACKAGE-PRODUCT:Foo@11"}]}]}},
      {"type":"project","contents":{"guid":"PACKAGE:other@11","targets":["other-module"]}},
      {"type":"target","signature":"other-module","contents":{"name":"Other","guid":"PACKAGE-TARGET:Other@11",
        "dependencies":[{"guid":"PACKAGE-PRODUCT:Foo@11"}]}}
    ]
    """

    private static let packageIdentityOfModule = [
        "Foo": "upstream",
        "_Foo": "shim",
        "Client": "client",
        "Other": "other",
    ]

    private static let productProviders = [
        "shim": ["Foo": "upstream"],
        "client": ["Foo": "shim"],
        "other": ["Foo": "upstream"],
    ]

    private func disambiguatedTargets() throws -> [String: [String: Any]] {
        let manipulator = try PIFManipulator(jsonData: Data(Self.input.utf8))
        manipulator.disambiguateDuplicateProductGUIDs(
            packageIdentityOfModule: Self.packageIdentityOfModule,
            productProviders: Self.productProviders
        )
        let output = try #require(try JSONSerialization.jsonObject(with: manipulator.dump()) as? [[String: Any]])
        var targets: [String: [String: Any]] = [:]
        for object in output where object["type"] as? String == "target" {
            let signature = try #require(object["signature"] as? String)
            targets[signature] = try #require(object["contents"] as? [String: Any])
        }
        return targets
    }

    private func dependencyGUIDs(_ target: [String: Any]?) -> [String] {
        (target?["dependencies"] as? [[String: Any]] ?? []).compactMap { $0["guid"] as? String }
    }

    private func frameworkReferences(_ target: [String: Any]?) -> [String] {
        let phase = target?["frameworksBuildPhase"] as? [String: Any]
        return (phase?["buildFiles"] as? [[String: Any]] ?? []).compactMap { $0["targetReference"] as? String }
    }

    @Test func givesEachDuplicatedProductAUniqueGUID() throws {
        let targets = try disambiguatedTargets()
        let upstreamGUID = try #require(targets["up-product"]?["guid"] as? String)
        let shimGUID = try #require(targets["shim-product"]?["guid"] as? String)

        #expect(upstreamGUID != shimGUID)
        // Keep the `PACKAGE-PRODUCT:<name>@` shape so name-based matching keeps working.
        #expect(upstreamGUID.hasPrefix("PACKAGE-PRODUCT:Foo@"))
        #expect(shimGUID.hasPrefix("PACKAGE-PRODUCT:Foo@"))
    }

    @Test func pointsEachReferenceToTheProductOfTheDependedPackage() throws {
        let targets = try disambiguatedTargets()
        let upstreamGUID = try #require(targets["up-product"]?["guid"] as? String)
        let shimGUID = try #require(targets["shim-product"]?["guid"] as? String)
        try #require(upstreamGUID != shimGUID)

        // The shim's product and module re-vend the upstream product, not themselves.
        #expect(dependencyGUIDs(targets["shim-product"]) == [upstreamGUID, "PACKAGE-TARGET:_Foo@11"])
        #expect(frameworkReferences(targets["shim-product"]) == [upstreamGUID, "PACKAGE-TARGET:_Foo@11"])
        #expect(dependencyGUIDs(targets["shim-module"]) == [upstreamGUID])

        #expect(dependencyGUIDs(targets["client-module"]) == [shimGUID])
        let clientPhases = targets["client-module"]?["buildPhases"] as? [[String: Any]]
        let clientBuildFiles = clientPhases?.first?["buildFiles"] as? [[String: Any]] ?? []
        #expect(clientBuildFiles.compactMap { $0["targetReference"] as? String } == [shimGUID])

        #expect(dependencyGUIDs(targets["other-module"]) == [upstreamGUID])
    }

    @Test func leavesUniqueProductGUIDsUntouched() throws {
        let input = """
        [
          {"type":"project","contents":{"guid":"PACKAGE:upstream@11","targets":["up-product","up-module"]}},
          {"type":"target","signature":"up-product","contents":{"name":"Foo_1_PackageProduct","guid":"PACKAGE-PRODUCT:Foo@11",
            "dependencies":[{"guid":"PACKAGE-TARGET:Foo@11"}]}},
          {"type":"target","signature":"up-module","contents":{"name":"Foo","guid":"PACKAGE-TARGET:Foo@11"}},
          {"type":"project","contents":{"guid":"PACKAGE:client@11","targets":["client-module"]}},
          {"type":"target","signature":"client-module","contents":{"name":"Client","guid":"PACKAGE-TARGET:Client@11",
            "dependencies":[{"guid":"PACKAGE-PRODUCT:Foo@11"}]}}
        ]
        """
        let manipulator = try PIFManipulator(jsonData: Data(input.utf8))
        let before = try JSONSerialization.jsonObject(with: manipulator.dump()) as? NSArray

        manipulator.disambiguateDuplicateProductGUIDs(
            packageIdentityOfModule: ["Foo": "upstream", "Client": "client"],
            productProviders: ["client": ["Foo": "upstream"]]
        )

        let after = try JSONSerialization.jsonObject(with: manipulator.dump()) as? NSArray
        #expect(before == after)
    }

    @Test func leavesTheDuplicateUnchangedWhenAReferenceCannotBeResolved() throws {
        let manipulator = try PIFManipulator(jsonData: Data(Self.input.utf8))
        let before = try JSONSerialization.jsonObject(with: manipulator.dump()) as? NSArray
        var providers = Self.productProviders
        providers["client"] = nil

        manipulator.disambiguateDuplicateProductGUIDs(
            packageIdentityOfModule: Self.packageIdentityOfModule,
            productProviders: providers
        )

        // Renaming the owners alone would leave `Client` referring to a GUID that no longer exists.
        let after = try JSONSerialization.jsonObject(with: manipulator.dump()) as? NSArray
        #expect(before == after)
    }

    @Test func leavesTheDuplicateUnchangedWhenAnOwnerCannotBeResolved() throws {
        let manipulator = try PIFManipulator(jsonData: Data(Self.input.utf8))
        let before = try JSONSerialization.jsonObject(with: manipulator.dump()) as? NSArray
        var packageIdentityOfModule = Self.packageIdentityOfModule
        packageIdentityOfModule["_Foo"] = nil

        manipulator.disambiguateDuplicateProductGUIDs(
            packageIdentityOfModule: packageIdentityOfModule,
            productProviders: Self.productProviders
        )

        let after = try JSONSerialization.jsonObject(with: manipulator.dump()) as? NSArray
        #expect(before == after)
    }
}
