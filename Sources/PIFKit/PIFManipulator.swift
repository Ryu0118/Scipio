import Foundation
import SwiftyJSON

package enum PIFDependency: Hashable {
    case target(String)
    case product(String)
}

/// Manipulates PIF JSON data
package final class PIFManipulator {
    private var topLevelObject: JSON

    /// Initialize PIFManipulator with JSON data
    /// - Parameters jsonData: JSON data
    package init(jsonData: Data) throws {
        self.topLevelObject = try JSON(data: jsonData)
    }

    /// Update targets in PIF JSON data
    /// - Parameters modifier: Closure to modify Target
    package func updateTargets(_ modifier: (inout Target) -> Void) {
        for index in 0..<topLevelObject.arrayValue.count {
            guard topLevelObject[index]["type"].stringValue == "target", var target = try? Target(from: topLevelObject[index]["contents"]) else {
                continue
            }

            modifier(&target)
            apply(target, to: &topLevelObject[index])
        }
    }

    package func removeHostMacroDependencies(
        _ dependenciesByTarget: [String: Set<PIFDependency>], productDependencies: [String: Set<PIFDependency>] = [:]
    ) {
        let targets = topLevelObject.arrayValue.filter { $0["type"].stringValue == "target" }
        for index in 0..<topLevelObject.arrayValue.count where topLevelObject[index]["type"].stringValue == "target" {
            let contents = topLevelObject[index]["contents"]
            let targetName = contents["name"].stringValue
            let guid = contents["guid"].stringValue
            let hostDependencies: Set<PIFDependency>
            if let product = productDependencies.first(where: { Self.guidMatches(guid, dependency: .product($0.key)) }) {
                hostDependencies = product.value
            } else if !guid.hasPrefix("PACKAGE-PRODUCT:"), let dependencies = dependenciesByTarget[targetName] {
                hostDependencies = dependencies
            } else {
                continue
            }

            let guids = Set(targets.compactMap { candidate -> String? in
                let candidateName = candidate["contents"]["name"].stringValue
                let candidateGUID = candidate["contents"]["guid"].stringValue
                guard hostDependencies.contains(where: { dependency in
                    switch dependency {
                    case .target(let name):
                        candidateName == name && !candidateGUID.hasPrefix("PACKAGE-PRODUCT:")
                    case .product:
                        Self.guidMatches(candidateGUID, dependency: dependency)
                    }
                }) else { return nil }
                return candidateGUID
            })
            func isHostReference(_ guid: String) -> Bool {
                guids.contains(guid) || hostDependencies.contains {
                    Self.guidMatches(guid, dependency: $0)
                }
            }
            if let dependencies = contents["dependencies"].array {
                topLevelObject[index]["contents"]["dependencies"].arrayObject = dependencies
                    .filter { !isHostReference($0["guid"].stringValue) }.map(\.object)
            }
            if let phases = contents["buildPhases"].array {
                var updated = phases
                for phaseIndex in updated.indices {
                    guard let files = updated[phaseIndex]["buildFiles"].array else { continue }
                    updated[phaseIndex]["buildFiles"].arrayObject = files
                        .filter { !isHostReference($0["targetReference"].stringValue) }.map(\.object)
                }
                topLevelObject[index]["contents"]["buildPhases"].arrayObject = updated.map(\.object)
            }
        }
    }

    /// Gives a unique GUID to each package product target whose GUID is shared with a product of another package.
    ///
    /// `swift package dump-pif --build-system xcode` derives a product target GUID from the product name only,
    /// so two packages vending a product with the same name produce duplicate GUIDs and swbuild refuses to load
    /// the workspace ("The workspace contains multiple targets with the same GUID").
    /// Each duplicated GUID gets the owning package identity appended, and every reference to it is pointed at
    /// the product of the package that the referencing package actually depends on.
    /// A duplicated GUID is left unchanged, together with all references to it, when any of its owners or of the
    /// providers of its references cannot be determined; swbuild then reports the duplicate as before.
    /// - Parameters:
    ///   - packageIdentityOfModule: The identity of the package defining each module, keyed by module name.
    ///   - productProviders: For each package identity, the identity of the package providing each product
    ///     the package depends on, keyed by product name.
    package func disambiguateDuplicateProductGUIDs(
        packageIdentityOfModule: [String: String],
        productProviders: [String: [String: String]]
    ) {
        let objects = topLevelObject.arrayValue
        let targetIndices = objects.indices.filter { objects[$0]["type"].stringValue == "target" }

        var productTargetIndicesByGUID: [String: [Int]] = [:]
        for index in targetIndices {
            let guid = objects[index]["contents"]["guid"].stringValue
            guard guid.hasPrefix(Self.productGUIDPrefix) else { continue }
            productTargetIndicesByGUID[guid, default: []].append(index)
        }
        let duplicatedGUIDs = productTargetIndicesByGUID.filter { $0.value.count > 1 }
        guard !duplicatedGUIDs.isEmpty else { return }

        let packageIdentityOfTarget = resolvePackageIdentityOfTargets(packageIdentityOfModule: packageIdentityOfModule)
        let referencePaths = targetIndices.map { (index: $0, paths: Self.referencePaths(in: objects[$0]["contents"])) }

        for (guid, ownerIndices) in duplicatedGUIDs {
            // Rewrite a GUID only when every owner and every reference resolves,
            // so a partial rewrite never leaves a reference to a GUID that no longer exists.
            let owners = ownerIndices.compactMap { packageIdentityOfTarget[$0] }
            guard owners.count == ownerIndices.count, Set(owners).count == owners.count,
                  let productName = Self.productName(ofGUID: guid) else {
                continue
            }
            let uniqueGUIDs = Dictionary(uniqueKeysWithValues: owners.map { ($0, "\(guid)@\($0)") })

            var rewrites: [ReferenceRewrite] = []
            var isResolvable = true
            for (index, paths) in referencePaths {
                for path in paths where objects[index]["contents"][path].stringValue == guid {
                    guard let packageIdentity = packageIdentityOfTarget[index],
                          let provider = productProviders[packageIdentity]?[productName],
                          let uniqueGUID = uniqueGUIDs[provider] else {
                        isResolvable = false
                        break
                    }
                    rewrites.append(ReferenceRewrite(index: index, path: path, guid: uniqueGUID))
                }
                if !isResolvable { break }
            }
            guard isResolvable else { continue }

            for (index, owner) in zip(ownerIndices, owners) {
                topLevelObject[index]["contents"]["guid"].string = uniqueGUIDs[owner]
            }
            for rewrite in rewrites {
                topLevelObject[rewrite.index]["contents"][rewrite.path].string = rewrite.guid
            }
        }
    }

    private struct ReferenceRewrite {
        var index: Int
        var path: [any JSONSubscriptType]
        var guid: String
    }

    /// Paths of the values referring to other targets by GUID in the contents of a target.
    private static func referencePaths(in contents: JSON) -> [[any JSONSubscriptType]] {
        var paths: [[any JSONSubscriptType]] = contents["dependencies"].arrayValue.indices.map { ["dependencies", $0, "guid"] }
        paths += contents["frameworksBuildPhase"]["buildFiles"].arrayValue.indices.map {
            ["frameworksBuildPhase", "buildFiles", $0, "targetReference"]
        }
        for phaseIndex in contents["buildPhases"].arrayValue.indices {
            paths += contents["buildPhases"][phaseIndex]["buildFiles"].arrayValue.indices.map {
                ["buildPhases", phaseIndex, "buildFiles", $0, "targetReference"]
            }
        }
        return paths
    }

    /// Resolves the identity of the package owning each target, keyed by the index of the target object.
    ///
    /// A project lists the signatures of its targets; the package is identified by a module target it contains.
    private func resolvePackageIdentityOfTargets(packageIdentityOfModule: [String: String]) -> [Int: String] {
        let objects = topLevelObject.arrayValue
        var targetIndexBySignature: [String: Int] = [:]
        for index in objects.indices where objects[index]["type"].stringValue == "target" {
            targetIndexBySignature[objects[index]["signature"].stringValue] = index
        }

        var result: [Int: String] = [:]
        for project in objects where project["type"].stringValue == "project" {
            let indices = project["contents"]["targets"].arrayValue.compactMap { targetIndexBySignature[$0.stringValue] }
            let packageIdentity = indices.lazy.compactMap { index -> String? in
                let contents = objects[index]["contents"]
                guard !contents["guid"].stringValue.hasPrefix(Self.productGUIDPrefix) else { return nil }
                return packageIdentityOfModule[contents["name"].stringValue]
            }.first
            guard let packageIdentity else { continue }
            for index in indices {
                result[index] = packageIdentity
            }
        }
        return result
    }

    private static let productGUIDPrefix = "PACKAGE-PRODUCT:"

    /// Extracts `Foo` from a product GUID such as `PACKAGE-PRODUCT:Foo@11`.
    private static func productName(ofGUID guid: String) -> String? {
        guard guid.hasPrefix(productGUIDPrefix) else { return nil }
        let name = guid.dropFirst(productGUIDPrefix.count)
        return String(name.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).first ?? name)
    }

    private static func guidMatches(_ guid: String, dependency: PIFDependency) -> Bool {
        let prefix = switch dependency {
        case .target(let name): "PACKAGE-TARGET:\(name)"
        case .product(let name): "PACKAGE-PRODUCT:\(name)"
        }
        return guid == prefix || guid.hasPrefix("\(prefix)@")
    }

    /// Dump manipulating JSON data
    /// - Returns: JSON data
    package func dump() throws -> Data {
        try topLevelObject.rawData(options: [.prettyPrinted])
    }

    /// Apply target to JSON object
    /// Currently, Target is a subset of an actual PIF target. So, we have to apply only the properties that are present in the Target.
    /// - Parameters target: Target to apply
    /// - Parameters pifObject: JSON object to apply the target to
    private func apply(_ target: Target, to pifObject: inout JSON) {
        pifObject["contents"]["name"].string = target.name
        pifObject["contents"]["productTypeIdentifier"].string = target.productType?.rawValue

        let jsonEncoder = JSONEncoder()
        pifObject["contents"]["buildConfigurations"].arrayObject = target.buildConfigurations.compactMap { try? $0.toJSON(using: jsonEncoder) }
    }
}

extension BuildConfiguration {
    fileprivate func toJSON(using encoder: JSONEncoder = JSONEncoder()) throws -> JSON {
        let data = try encoder.encode(self)
        return try JSON(data: data)
    }
}
