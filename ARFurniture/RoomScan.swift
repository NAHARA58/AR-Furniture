import SwiftUI
import RoomPlan
import simd

/// RoomPlan で部屋をスキャンする画面
struct RoomScanView: View {
    let onDone: (Room) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = RoomScanController()

    var body: some View {
        ZStack {
            RoomCaptureRep(controller: controller).ignoresSafeArea()
            VStack {
                HStack {
                    Button("キャンセル") { controller.stop(); dismiss() }
                        .buttonStyle(.bordered)
                    Spacer()
                    if !controller.stopped {
                        Button("スキャン完了") { controller.stop() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding()
                Spacer()
                if controller.stopped {
                    VStack(spacing: 10) {
                        if let room = controller.makeRoom() {
                            Text(room.sizeText).font(.headline)
                            if !room.detected.isEmpty {
                                Text("家具を \(room.detected.count) 件検出しました").font(.footnote)
                            }
                            Button("この部屋を保存") { onDone(room); dismiss() }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                        } else if controller.errorText != nil || controller.result != nil {
                            Text(controller.errorText ?? "壁を検出できませんでした。もう一度スキャンしてください。")
                                .font(.footnote).multilineTextAlignment(.center)
                        } else {
                            ProgressView("部屋のデータを作成中…")
                        }
                    }
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.bottom, 30)
                } else {
                    Text("部屋の中をゆっくり歩き、壁・床・家具をカメラに映してください")
                        .font(.footnote).padding(10)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                        .padding(.bottom, 30)
                }
            }
        }
    }
}

struct RoomCaptureRep: UIViewRepresentable {
    let controller: RoomScanController
    func makeUIView(context: Context) -> RoomCaptureView { controller.makeView() }
    func updateUIView(_ uiView: RoomCaptureView, context: Context) {}
}

final class RoomScanController: NSObject, ObservableObject, RoomCaptureViewDelegate {
    @Published var stopped = false
    @Published var result: CapturedRoom?
    @Published var errorText: String?
    private var view: RoomCaptureView?

    override init() { super.init() }
    required init?(coder: NSCoder) { super.init() }
    func encode(with coder: NSCoder) {}

    func makeView() -> RoomCaptureView {
        let v = RoomCaptureView(frame: .zero)
        v.delegate = self
        v.captureSession.run(configuration: RoomCaptureSession.Configuration())
        view = v
        return v
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        view?.captureSession.stop()
    }

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        DispatchQueue.main.async {
            self.result = processedResult
            if let error { self.errorText = error.localizedDescription }
        }
    }

    /// スキャン結果から部屋の寸法（いちばん長い壁の向きに合わせた外枠）と検出家具を作る
    func makeRoom() -> Room? {
        guard let r = result, let longest = r.walls.max(by: { $0.dimensions.x < $1.dimensions.x }) else { return nil }
        let a = longest.transform.columns.0
        let yaw = atan2(a.z, a.x)
        let cs = cos(yaw), sn = sin(yaw)
        var minX = Float.greatestFiniteMagnitude, maxX = -Float.greatestFiniteMagnitude
        var minZ = Float.greatestFiniteMagnitude, maxZ = -Float.greatestFiniteMagnitude
        var maxH: Float = 0
        for w in r.walls {
            let t = w.transform
            let c = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
            let dir = SIMD3<Float>(t.columns.0.x, t.columns.0.y, t.columns.0.z)
            for s: Float in [-0.5, 0.5] {
                let p = c + dir * (w.dimensions.x * s)
                let x2 = p.x * cs + p.z * sn
                let z2 = -p.x * sn + p.z * cs
                minX = min(minX, x2); maxX = max(maxX, x2)
                minZ = min(minZ, z2); maxZ = max(maxZ, z2)
            }
            maxH = max(maxH, w.dimensions.y)
        }
        let cm: (Float) -> Double = { (Double($0) * 1000).rounded() / 10 }
        var room = Room(name: "スキャンした部屋", widthCm: cm(maxX - minX), depthCm: cm(maxZ - minZ),
                        heightCm: cm(maxH > 0 ? maxH : 2.4))
        room.scanned = true
        room.detected = r.objects.map { o in
            DetectedObject(name: Self.name(o.category),
                           widthCm: cm(o.dimensions.x), depthCm: cm(o.dimensions.z), heightCm: cm(o.dimensions.y))
        }
        return room
    }

    static func name(_ c: CapturedRoom.Object.Category) -> String {
        switch c {
        case .storage: return "収納"
        case .refrigerator: return "冷蔵庫"
        case .stove: return "コンロ"
        case .bed: return "ベッド"
        case .sink: return "シンク"
        case .washerDryer: return "洗濯機"
        case .toilet: return "トイレ"
        case .bathtub: return "浴槽"
        case .oven: return "オーブン"
        case .dishwasher: return "食洗機"
        case .table: return "テーブル"
        case .sofa: return "ソファ"
        case .chair: return "椅子"
        case .fireplace: return "暖炉"
        case .television: return "テレビ"
        case .stairs: return "階段"
        @unknown default: return "家具"
        }
    }
}
