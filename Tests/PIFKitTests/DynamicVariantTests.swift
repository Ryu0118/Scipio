import Foundation
import Testing
@testable import PIFKit

@Suite("swiftbuild PIFの動的バリアントのtargetだけが取り除かれ、残りは変わらない")
struct DynamicVariantTests {
    @Test("variantのtargetを消し、残りのtargetのdynamicTargetVariantGuidを消し、projectのtargetsからsignatureを外す")
    func removesVariantsAndKeepsEverythingElse() throws {
        // kills: variantを消してもprojectのtargets配列にsignatureが残る / 生き残るtargetにキーが残る / 順序が崩れる
        let input = """
        [
          \(Self.workspace),
          \(Self.project(signature: "sig-Project", guid: "PACKAGE:pkg", targets: ["sig-Foo", "sig-Bar", "sig-Tests", "sig-FooDyn", "sig-BarDyn"])),
          \(Self.target(signature: "sig-Foo", name: "Foo", guid: "PACKAGE-TARGET:Foo", variant: "PACKAGE-TARGET:Foo-dynamic")),
          \(Self.target(signature: "sig-Bar", name: "Bar", guid: "PACKAGE-TARGET:Bar", variant: "PACKAGE-TARGET:Bar-dynamic",
                        dependencies: ["PACKAGE-TARGET:Foo"])),
          \(Self.target(signature: "sig-Tests", name: "pkgTests", guid: "PACKAGE-PRODUCT:pkg-Tests")),
          \(Self.target(signature: "sig-FooDyn", name: "Foo", guid: "PACKAGE-TARGET:Foo-dynamic")),
          \(Self.target(signature: "sig-BarDyn", name: "Bar", guid: "PACKAGE-TARGET:Bar-dynamic", dependencies: ["PACKAGE-TARGET:Foo"])),
          \(Self.project(signature: "sig-Aggregate", guid: "AGGREGATE", targets: ["sig-All"])),
          \(Self.target(signature: "sig-All", name: "All", guid: "ALL", dependencies: ["PACKAGE-TARGET:Foo", "PACKAGE-TARGET:Bar"]))
        ]
        """
        let manipulator = try PIFManipulator(jsonData: Data(input.utf8))

        manipulator.removeDynamicTargetVariants()

        let output = try Self.parse(manipulator.dump())
        #expect(output.compactMap { $0["signature"] as? String } == [
            "sig-Workspace", "sig-Project", "sig-Foo", "sig-Bar", "sig-Tests", "sig-Aggregate", "sig-All",
        ])
        #expect(try Self.projectTargets(of: output, signature: "sig-Project") == ["sig-Foo", "sig-Bar", "sig-Tests"])
        #expect(try Self.projectTargets(of: output, signature: "sig-Aggregate") == ["sig-All"])
        #expect(!(try Self.text(of: manipulator).contains("dynamicTargetVariantGuid")))

        let original = try Self.parse(Data(input.utf8))
        let survivors = original.filter { !["sig-FooDyn", "sig-BarDyn"].contains($0["signature"] as? String) }
        for (actual, expected) in zip(output, survivors) {
            let isProject = actual["type"] as? String == "project"
            if isProject { continue }
            #expect(NSDictionary(dictionary: actual).isEqual(to: Self.removingVariantKey(expected)))
        }
    }

    @Test("variantがそれを参照するtargetより前に並んでいても消える")
    func removesVariantListedBeforeItsOwner() throws {
        // kills: 先頭から1回だけ走査して、参照元より前にあるvariantを取り逃がす
        let input = """
        [
          \(Self.project(signature: "sig-Project", guid: "PACKAGE:pkg", targets: ["sig-FooDyn", "sig-Foo"])),
          \(Self.target(signature: "sig-FooDyn", name: "Foo", guid: "PACKAGE-TARGET:Foo-dynamic")),
          \(Self.target(signature: "sig-Foo", name: "Foo", guid: "PACKAGE-TARGET:Foo", variant: "PACKAGE-TARGET:Foo-dynamic"))
        ]
        """
        let manipulator = try PIFManipulator(jsonData: Data(input.utf8))

        manipulator.removeDynamicTargetVariants()

        let output = try Self.parse(manipulator.dump())
        #expect(output.compactMap { $0["signature"] as? String } == ["sig-Project", "sig-Foo"])
        #expect(try Self.projectTargets(of: output, signature: "sig-Project") == ["sig-Foo"])
    }

    @Test("variantが無いPIFは何も変えない")
    func isNoOpWithoutVariants() throws {
        // kills: variantが無い時にtargetやsignatureを消す / 余計な書き換えをする
        let input = """
        [
          \(Self.workspace),
          \(Self.project(signature: "sig-Project", guid: "PACKAGE:pkg", targets: ["sig-Foo", "sig-Bar"])),
          \(Self.target(signature: "sig-Foo", name: "Foo", guid: "PACKAGE-TARGET:Foo")),
          \(Self.target(signature: "sig-Bar", name: "Bar", guid: "PACKAGE-TARGET:Bar", dependencies: ["PACKAGE-TARGET:Foo"]))
        ]
        """
        let manipulator = try PIFManipulator(jsonData: Data(input.utf8))

        manipulator.removeDynamicTargetVariants()

        let output = try Self.parse(manipulator.dump())
        let original = try Self.parse(Data(input.utf8))
        #expect(NSArray(array: output).isEqual(to: original))
    }

    @Test("名前が同じでもguidが違うtargetは消さない")
    func keepsSameNamedTargetWithDifferentGUID() throws {
        // kills: variantをguidでなくnameで探して、同名の別targetを消す
        let input = """
        [
          \(Self.project(signature: "sig-Project", guid: "PACKAGE:pkg", targets: ["sig-Foo", "sig-FooDyn", "sig-FooOther"])),
          \(Self.target(signature: "sig-Foo", name: "Foo", guid: "PACKAGE-TARGET:Foo", variant: "PACKAGE-TARGET:Foo-dynamic")),
          \(Self.target(signature: "sig-FooDyn", name: "Foo", guid: "PACKAGE-TARGET:Foo-dynamic")),
          \(Self.target(signature: "sig-FooOther", name: "Foo", guid: "PACKAGE-TARGET:Foo-other"))
        ]
        """
        let manipulator = try PIFManipulator(jsonData: Data(input.utf8))

        manipulator.removeDynamicTargetVariants()

        let output = try Self.parse(manipulator.dump())
        #expect(output.compactMap { $0["signature"] as? String } == ["sig-Project", "sig-Foo", "sig-FooOther"])
        #expect(try Self.projectTargets(of: output, signature: "sig-Project") == ["sig-Foo", "sig-FooOther"])
    }

    @Test("参照先のvariantが存在しなくても、キーだけを消して他は変えない")
    func toleratesVariantGUIDWithoutMatchingTarget() throws {
        // kills: 参照先が無い時にcrashする / targetごと消す / キーを残す / 無関係のtargetやsignatureを消す
        let input = """
        [
          \(Self.project(signature: "sig-Project", guid: "PACKAGE:pkg", targets: ["sig-Foo", "sig-Bar"])),
          \(Self.target(signature: "sig-Foo", name: "Foo", guid: "PACKAGE-TARGET:Foo", variant: "PACKAGE-TARGET:Missing-dynamic")),
          \(Self.target(signature: "sig-Bar", name: "Bar", guid: "PACKAGE-TARGET:Bar"))
        ]
        """
        let manipulator = try PIFManipulator(jsonData: Data(input.utf8))

        manipulator.removeDynamicTargetVariants()

        let output = try Self.parse(manipulator.dump())
        #expect(output.compactMap { $0["signature"] as? String } == ["sig-Project", "sig-Foo", "sig-Bar"])
        #expect(try Self.projectTargets(of: output, signature: "sig-Project") == ["sig-Foo", "sig-Bar"])
        #expect(!(try Self.text(of: manipulator).contains("dynamicTargetVariantGuid")))
    }

    @Test("2回呼んでも1回と同じ結果になる")
    func isIdempotent() throws {
        // kills: 2回目の呼び出しで余計なtargetやsignatureを消す
        let input = """
        [
          \(Self.project(signature: "sig-Project", guid: "PACKAGE:pkg", targets: ["sig-Foo", "sig-Bar", "sig-FooDyn"])),
          \(Self.target(signature: "sig-Foo", name: "Foo", guid: "PACKAGE-TARGET:Foo", variant: "PACKAGE-TARGET:Foo-dynamic")),
          \(Self.target(signature: "sig-Bar", name: "Bar", guid: "PACKAGE-TARGET:Bar")),
          \(Self.target(signature: "sig-FooDyn", name: "Foo", guid: "PACKAGE-TARGET:Foo-dynamic"))
        ]
        """
        let once = try PIFManipulator(jsonData: Data(input.utf8))
        once.removeDynamicTargetVariants()
        let twice = try PIFManipulator(jsonData: Data(input.utf8))
        twice.removeDynamicTargetVariants()
        twice.removeDynamicTargetVariants()

        let onceOutput = try Self.parse(once.dump())
        let twiceOutput = try Self.parse(twice.dump())
        #expect(NSArray(array: onceOutput).isEqual(to: twiceOutput))
    }

    @Test("variantを消した後のPIFで、残ったtargetだけがswiftStaticLibraryとして走査される")
    func remainingTargetsAreVisitedWithSwiftStaticLibraryType() throws {
        // kills: variantがupdateTargetsに残る / swiftbuildのstatic libraryのtargetがdecodeできず走査から落ちる
        let input = """
        [
          \(Self.project(signature: "sig-Project", guid: "PACKAGE:pkg", targets: ["sig-Foo", "sig-FooDyn"])),
          \(Self.target(signature: "sig-Foo", name: "Foo", guid: "PACKAGE-TARGET:Foo", variant: "PACKAGE-TARGET:Foo-dynamic",
                        productType: "org.swift.product-type.library.static")),
          \(Self.target(signature: "sig-FooDyn", name: "FooDynamicVariant", guid: "PACKAGE-TARGET:Foo-dynamic",
                        productType: "com.apple.product-type.library.dynamic"))
        ]
        """
        let manipulator = try PIFManipulator(jsonData: Data(input.utf8))
        manipulator.removeDynamicTargetVariants()

        var visited: [(name: String, productType: Target.ProductType?)] = []
        manipulator.updateTargets { visited.append(($0.name, $0.productType)) }

        #expect(visited.map(\.name) == ["Foo"])
        #expect(visited.map(\.productType) == [.swiftStaticLibrary])
    }

    private static let workspace = """
    {"type":"workspace","signature":"sig-Workspace","contents":{"guid":"Workspace:pkg","name":"pkg","projects":["sig-Project"]}}
    """

    private static func project(signature: String, guid: String, targets: [String]) -> String {
        let list = targets.map { "\"\($0)\"" }.joined(separator: ",")
        return """
        {"type":"project","signature":"\(signature)","contents":{"guid":"\(guid)","projectName":"pkg","targets":[\(list)]}}
        """
    }

    private static func target(
        signature: String,
        name: String,
        guid: String,
        variant: String? = nil,
        dependencies: [String] = [],
        productType: String = "org.swift.product-type.library.static"
    ) -> String {
        let variantField = variant.map { ",\"dynamicTargetVariantGuid\":\"\($0)\"" } ?? ""
        let deps = dependencies.map { "{\"guid\":\"\($0)\"}" }.joined(separator: ",")
        return """
        {"type":"target","signature":"\(signature)","contents":{"approvedByUser":"true","buildConfigurations":[],"buildPhases":[],\
        "buildRules":[],"customTasks":[],"dependencies":[\(deps)],"guid":"\(guid)","name":"\(name)",\
        "productReference":{"guid":"PRODUCTREF-\(guid)","name":"$(EXECUTABLE_NAME)","type":"file"},\
        "productTypeIdentifier":"\(productType)","type":"standard"\(variantField)}}
        """
    }

    private static func parse(_ data: Data) throws -> [[String: Any]] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    }

    private static func text(of manipulator: PIFManipulator) throws -> String {
        try #require(String(data: manipulator.dump(), encoding: .utf8))
    }

    private static func projectTargets(of objects: [[String: Any]], signature: String) throws -> [String] {
        let project = try #require(objects.first { $0["signature"] as? String == signature })
        let contents = try #require(project["contents"] as? [String: Any])
        return try #require(contents["targets"] as? [String])
    }

    private static func removingVariantKey(_ object: [String: Any]) -> [String: Any] {
        var object = object
        guard var contents = object["contents"] as? [String: Any] else { return object }
        contents.removeValue(forKey: "dynamicTargetVariantGuid")
        object["contents"] = contents
        return object
    }
}
