import XCTest
@testable import FaleMenos

final class ModelFilesTests: XCTestCase {
    /// The signed build must be self-contained, even with no Application Support folder.
    func testBundledReaderIncludesAllOfflineAssets() throws {
        guard let folder = ProcessInfo.processInfo.environment["SPEECHLESS_TEST_FLARE_DIR"] else {
            throw XCTSkip("Set SPEECHLESS_TEST_FLARE_DIR to the staged app’s Resources/FLARE folder.")
        }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        let manifest = try Data(contentsOf: directory.appending(path: "manifest.json"))
        let info = try XCTUnwrap(JSONSerialization.jsonObject(with: manifest) as? [String: Any])
        let vsr = info["language"] as? String == "pt"
        XCTAssertEqual(info["decoder"] as? String, vsr ? "vsr-pt" : "small")
        // The English pack predates language packs and says no language. The
        // Portuguese one names it, its dictionary and its punctuation pair.
        let portuguese = vsr || info["language"] as? String == "pt-BR"
        var expected: Set<String> = portuguese
            ? ["manifest.json", "LICENSE", "LICENSE.Punctuation", "encoder.safetensors", "decoder.safetensors",
               "dict.wrd.txt", "landmarks.task", "sp.model", "model.onnx"]
            : ["manifest.json", "LICENSE", "encoder.safetensors", "decoder.safetensors", "landmarks.task",
               "english.model", "english.onnx"]
        if vsr {
            expected.subtract(["encoder.safetensors", "decoder.safetensors"])
            expected.insert("reader.safetensors")
            XCTAssertEqual(info["licence"] as? String, "CC BY-NC 4.0")
        }
        if portuguese {
            XCTAssertEqual(info["dictionary"] as? String, "dict.wrd.txt")
            XCTAssertEqual(info["punctuation"] as? [String], ["sp.model", "model.onnx"])
        }
        XCTAssertEqual(info["name"] as? String, vsr ? "vsr-pt" : (portuguese ? "flare-large-pt-BR" : "flare-large-mit"))
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(Set(files.filter { !$0.hasPrefix(".") }), expected)
        for name in expected {
            let file = directory.appending(path: name)
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            XCTAssertEqual(values.isRegularFile, true, name)
            XCTAssertEqual(values.isSymbolicLink, false, name)
            XCTAssertGreaterThan(values.fileSize ?? 0, 0, name)
        }
    }
}
