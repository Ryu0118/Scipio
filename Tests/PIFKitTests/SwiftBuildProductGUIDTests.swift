import Foundation
import Testing
@testable import PIFKit

@Suite("ホスト専用のproduct依存はGUIDの形（xcode / swiftbuild）を問わず外れ、無関係なGUIDは外れない")
struct SwiftBuildProductGUIDTests {
    struct Scenario: CustomTestStringConvertible {
        let guid: String
        let host: PIFDependency
        let isRemoved: Bool

        var testDescription: String { "\(guid) vs \(host) -> removed=\(isRemoved)" }
    }

    @Test("product依存のGUIDが一致する時だけ、依存とbuildFileから外れる", arguments: [
        // swiftbuild形: PACKAGE-PRODUCT:<package identity>_<name>.<name>
        Scenario(guid: "PACKAGE-PRODUCT:pkg_Foo.Foo", host: .product("Foo"), isRemoved: true),
        Scenario(guid: "PACKAGE-PRODUCT:my-pkg_Foo.Foo", host: .product("Foo"), isRemoved: true),
        Scenario(guid: "PACKAGE-PRODUCT:my_pkg_Foo.Foo", host: .product("Foo"), isRemoved: true),
        Scenario(guid: "PACKAGE-PRODUCT:pkg_Foo_Bar.Foo_Bar", host: .product("Foo_Bar"), isRemoved: true),
        // xcode形（既存の挙動を保つ）
        Scenario(guid: "PACKAGE-PRODUCT:Foo", host: .product("Foo"), isRemoved: true),
        Scenario(guid: "PACKAGE-PRODUCT:Foo@11", host: .product("Foo"), isRemoved: true),
        // kills: 末尾が同じだけの別productを巻き込む（endsWith比較）
        Scenario(guid: "PACKAGE-PRODUCT:pkg_FooBar.FooBar", host: .product("Bar"), isRemoved: false),
        // kills: 前方が同じだけの別productを巻き込む（prefix比較）
        Scenario(guid: "PACKAGE-PRODUCT:pkg_FooBar.FooBar", host: .product("Foo"), isRemoved: false),
        Scenario(guid: "PACKAGE-PRODUCT:pkg_xFoo.xFoo", host: .product("Foo"), isRemoved: false),
        // kills: ドットの後ろだけを見る / 前だけを見る
        Scenario(guid: "PACKAGE-PRODUCT:pkg_Foo.Bar", host: .product("Bar"), isRemoved: false),
        Scenario(guid: "PACKAGE-PRODUCT:pkg_Foo.Bar", host: .product("Foo"), isRemoved: false),
        // kills: 区切りの . を省いた形を許す
        Scenario(guid: "PACKAGE-PRODUCT:pkg_FooFoo", host: .product("Foo"), isRemoved: false),
        // kills: 名前を正規表現として扱い、. が任意の1文字に一致する
        Scenario(guid: "PACKAGE-PRODUCT:pkg_Foo.Foo", host: .product("F.o"), isRemoved: false),
        // kills: xcode形で@の区切りを見ず、前方一致で別productを巻き込む
        Scenario(guid: "PACKAGE-PRODUCT:FooBar", host: .product("Foo"), isRemoved: false),
        Scenario(guid: "PACKAGE-PRODUCT:FooBar@11", host: .product("Foo"), isRemoved: false),
        // kills: GUIDの名前空間（PACKAGE-TARGET / PACKAGE-PRODUCT）を区別しない
        Scenario(guid: "PACKAGE-TARGET:pkg_Foo.Foo", host: .product("Foo"), isRemoved: false),
        Scenario(guid: "PACKAGE-PRODUCT:pkg_Foo.Foo", host: .target("Foo"), isRemoved: false),
    ])
    func removesOnlyMatchingProductGUID(scenario: Scenario) throws {
        let otherGUID = "PACKAGE-PRODUCT:pkg_Unrelated.Unrelated"
        let input = """
        [
          {"type":"target","contents":{"name":"Foo-product","guid":"\(scenario.guid)"}},
          {"type":"target","contents":{"name":"Client","guid":"PACKAGE-TARGET:Client",
            "dependencies":[{"guid":"\(scenario.guid)"},{"guid":"\(otherGUID)"}],
            "buildPhases":[{"buildFiles":[{"targetReference":"\(scenario.guid)"},{"targetReference":"\(otherGUID)"}]}]}}
        ]
        """
        let manipulator = try PIFManipulator(jsonData: Data(input.utf8))

        manipulator.removeHostMacroDependencies(["Client": [scenario.host]])

        let output = try JSONSerialization.jsonObject(with: manipulator.dump()) as? [[String: Any]]
        let client = try #require(output?.last?["contents"] as? [String: Any])
        let expected = scenario.isRemoved ? [otherGUID] : [scenario.guid, otherGUID]
        let dependencies = try #require(client["dependencies"] as? [[String: Any]])
        #expect(dependencies.compactMap { $0["guid"] as? String } == expected)
        let phases = try #require(client["buildPhases"] as? [[String: Any]])
        let buildFiles = try #require(phases.first?["buildFiles"] as? [[String: Any]])
        #expect(buildFiles.compactMap { $0["targetReference"] as? String } == expected)
    }
}
