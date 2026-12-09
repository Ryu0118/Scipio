import Foundation
import Testing
@testable import PIFKit

@Suite("swiftbuild PIFのstatic libraryのproductTypeを読み書きできる")
struct SwiftStaticLibraryProductTypeTests {
    private let identifier = "org.swift.product-type.library.static"

    @Test("productTypeIdentifierがorg.swift.product-type.library.staticのTargetはswiftStaticLibraryにdecodeされる")
    func decodesSwiftStaticLibrary() throws {
        // kills: swiftbuild PIFのstatic libraryがunknownとして扱われる / decodeに失敗する
        let target = try JSONDecoder().decode(Target.self, from: Self.targetJSON(productType: identifier))

        #expect(target.productType == .swiftStaticLibrary)
    }

    @Test("swiftStaticLibraryをencodeすると元の文字列に戻る")
    func encodesBackToSameIdentifier() throws {
        // kills: encode時のrawValueが違い、書き戻したPIFのproductTypeが壊れる
        let target = try JSONDecoder().decode(Target.self, from: Self.targetJSON(productType: identifier))

        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(target)) as? [String: Any]

        #expect(encoded?["productTypeIdentifier"] as? String == identifier)
    }

    @Test("既存のunit-testのproductTypeはswiftStaticLibraryと取り違えない")
    func doesNotConfuseUnitTestType() throws {
        // kills: 新しいcaseが既存のproductTypeのdecodeを壊す
        let data = try FixtureLoader.load(named: "Target.json")
        let target = try JSONDecoder().decode(Target.self, from: data)

        #expect(target.productType == .unitTest)
        #expect(target.productType != .swiftStaticLibrary)
    }

    private static func targetJSON(productType: String) throws -> Data {
        let data = try FixtureLoader.load(named: "Target.json")
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["productTypeIdentifier"] = productType
        return try JSONSerialization.data(withJSONObject: object)
    }
}
