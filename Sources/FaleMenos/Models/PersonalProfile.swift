import Foundation

/// A single, removable VSR-PT profile. No images, per-frame features or labels.
struct PersonalProfile: Codable {
    static let location = URL.applicationSupportDirectory
        .appendingPathComponent("FaleMenos/Personal/vsr-pt-v1.json")
    let delta: [Float]
    var enabled: Bool

    static func valid(_ values: [Float]) -> Bool {
        values.count == 768 && values.allSatisfy { $0.isFinite && abs($0) <= 0.15 }
    }

    static func load(from url: URL = location) -> Self? {
        guard let data = try? Data(contentsOf: url), data.count <= 32768,
              let value = try? JSONDecoder().decode(Self.self, from: data), valid(value.delta) else { return nil }
        return value
    }

    func save(to url: URL) throws {
        guard Self.valid(delta) else { throw CocoaError(.fileWriteUnknown) }
        var dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var settings = URLResourceValues()
        settings.isExcludedFromBackup = true
        try dir.setResourceValues(settings)
        let data = try JSONEncoder().encode(self)
        try data.write(to: url, options: .atomic)
    }
}

struct PersonalTraining {
    private var mean = [Float](repeating: 0, count: 768)
    private var count = 0

    mutating func add(_ update: [Float]?) -> Bool {
        guard let update, count < 6, PersonalProfile.valid(update) else { return false }
        count += 1
        for i in mean.indices { mean[i] += (update[i] - mean[i]) / Float(count) }
        return true
    }

    var profile: PersonalProfile? {
        guard count == 6 else { return nil }
        return PersonalProfile(delta: mean, enabled: true)
    }
}
