import Foundation

struct PairingCode {
    let value: String
    let createdAt: Date
    static let lifetime: TimeInterval = 120

    init(value: String = String(format: "%06d", Int.random(in: 0..<1_000_000)), createdAt: Date = Date()) {
        precondition(value.count == 6 && value.allSatisfy(\.isNumber))
        self.value = value
        self.createdAt = createdAt
    }

    func isExpired(at date: Date = Date()) -> Bool {
        date.timeIntervalSince(createdAt) >= Self.lifetime
    }
}

enum SessionMode: String, Codable, CaseIterable, Identifiable {
    case seccondScreen = "Seccond Screen"

    var id: String { rawValue }
    var displayName: String { "Seccond Screen" }
}

enum StreamPreset: String, Codable, CaseIterable, Identifiable {
    case smooth = "Mượt"
    case standard = "Chuẩn"
    case sharp = "Nét"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .smooth: return "Smooth"
        case .standard: return "Standard"
        case .sharp: return "Sharp"
        }
    }
    var width: Int { self == .smooth ? 960 : self == .standard ? 1280 : 1920 }
    var height: Int { width * 9 / 16 }
    var fps: Int { 60 }
    var bitRate: Int { self == .smooth ? 3_000_000 : self == .standard ? 5_000_000 : 8_000_000 }
}

struct SessionControl: Codable {
    enum Kind: String, Codable { case device, mode, stopped }
    let kind: Kind
    var mode: SessionMode? = nil
    var deviceName: String? = nil
    var deviceType: String? = nil
}
