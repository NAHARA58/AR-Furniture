import Foundation
import SwiftUI

/// 家具の寸法の出どころ
enum SizeSource: String, Codable {
    case manual      // 手入力
    case objectScan  // Object Capture でスキャン
    case roomScan    // RoomPlan で検出

    var label: String {
        switch self {
        case .manual: return "手入力"
        case .objectScan: return "3Dスキャン"
        case .roomScan: return "部屋スキャンで検出"
        }
    }
}

/// 家具・家電 1 点
struct FurnitureItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    /// 横（幅）・縦（奥行き）・高さ（cm）。表示・配置はこの値に合わせる
    var widthCm: Double
    var depthCm: Double
    var heightCm: Double
    var source: SizeSource = .manual
    /// Documents/Models/ 内の USDZ ファイル名（スキャンした場合のみ）
    var modelFile: String?
    /// 3D モデル本来の大きさ（m）。寸法に合わせて拡大縮小するときの基準
    var nativeWidth: Double?
    var nativeDepth: Double?
    var nativeHeight: Double?
    /// 箱で表示するときの色（0〜1 の色相）
    var hue: Double = Double.random(in: 0...1)

    var color: Color { Color(hue: hue, saturation: 0.55, brightness: 0.9) }
    var uiColor: UIColor { UIColor(hue: hue, saturation: 0.55, brightness: 0.9, alpha: 1) }
    var sizeText: String { "横\(Self.fmt(widthCm)) × 縦\(Self.fmt(depthCm)) × 高さ\(Self.fmt(heightCm)) cm" }

    var modelURL: URL? {
        guard let f = modelFile else { return nil }
        let u = Store.modelsDir.appendingPathComponent(f)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    static func fmt(_ v: Double) -> String {
        v.rounded() == v ? String(Int(v)) : String(format: "%.1f", v)
    }
}

/// 部屋に置いた家具 1 つ分
struct Placement: Identifiable, Codable, Equatable {
    var id = UUID()
    var furnitureID: UUID
    /// 部屋の左上（奥・左の角）からの中心位置（cm）
    var xCm: Double
    var zCm: Double
    /// 上から見た回転（度、時計回り）
    var angleDeg: Double = 0
}

/// 部屋スキャンで検出された家具（取り込み候補）
struct DetectedObject: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var widthCm: Double
    var depthCm: Double
    var heightCm: Double
}

/// 部屋
struct Room: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var widthCm: Double   // 横
    var depthCm: Double   // 縦
    var heightCm: Double  // 高さ
    var scanned = false
    var placements: [Placement] = []
    var detected: [DetectedObject] = []

    var sizeText: String {
        "横\(FurnitureItem.fmt(widthCm)) × 縦\(FurnitureItem.fmt(depthCm)) × 高さ\(FurnitureItem.fmt(heightCm)) cm"
    }
}

/// データの保存先（アプリの Documents フォルダの JSON）
@MainActor
final class Store: ObservableObject {
    @Published var furniture: [FurnitureItem] = [] { didSet { save() } }
    @Published var rooms: [Room] = [] { didSet { save() } }

    private struct SaveData: Codable {
        var furniture: [FurnitureItem]
        var rooms: [Room]
    }

    nonisolated static var docs: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    nonisolated static var modelsDir: URL {
        let u = docs.appendingPathComponent("Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static var dataURL: URL { docs.appendingPathComponent("data.json") }

    private var loading = false

    init() {
        loading = true
        if let d = try? Data(contentsOf: Self.dataURL),
           let s = try? JSONDecoder().decode(SaveData.self, from: d) {
            furniture = s.furniture
            rooms = s.rooms
        } else {
            // 初回はサンプルを入れておく
            furniture = [
                FurnitureItem(name: "ソファ", widthCm: 180, depthCm: 85, heightCm: 80, hue: 0.58),
                FurnitureItem(name: "冷蔵庫", widthCm: 60, depthCm: 66, heightCm: 170, hue: 0.0),
                FurnitureItem(name: "ベッド（シングル）", widthCm: 100, depthCm: 200, heightCm: 40, hue: 0.1),
            ]
            rooms = [Room(name: "サンプルの部屋（6畳）", widthCm: 270, depthCm: 360, heightCm: 240)]
        }
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let s = SaveData(furniture: furniture, rooms: rooms)
        if let d = try? JSONEncoder().encode(s) {
            try? d.write(to: Self.dataURL, options: .atomic)
        }
    }

    func item(_ id: UUID) -> FurnitureItem? { furniture.first { $0.id == id } }

    func deleteFurniture(_ id: UUID) {
        if let f = item(id), let u = f.modelURL { try? FileManager.default.removeItem(at: u) }
        furniture.removeAll { $0.id == id }
        for i in rooms.indices { rooms[i].placements.removeAll { $0.furnitureID == id } }
    }
}
