import SwiftUI
import RealityKit

/// Object Capture で家具・家電をスキャンして USDZ を作る画面
struct ObjectCaptureFlow: View {
    let onDone: (FurnitureItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = CaptureModel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session = model.session {
                ObjectCaptureView(session: session)
                    .ignoresSafeArea()
                overlay
            } else {
                statusView
            }
        }
        .task { model.start() }
        .onChange(of: model.result) { _, r in
            if let r { onDone(r); dismiss() }
        }
        .statusBarHidden()
    }

    private var overlay: some View {
        VStack {
            HStack {
                Button("キャンセル") { model.cancel(); dismiss() }
                    .buttonStyle(.bordered).tint(.white)
                Spacer()
                if model.phase == .capturing {
                    Text("\(model.shots) 枚").font(.headline).foregroundStyle(.white)
                        .padding(8).background(.black.opacity(0.5), in: Capsule())
                }
            }
            .padding()
            Spacer()
            Text(model.hint)
                .font(.callout).foregroundStyle(.white).multilineTextAlignment(.center)
                .padding(10).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal)
            HStack(spacing: 12) {
                switch model.phase {
                case .ready:
                    Button("対象を検出する") { model.detect() }.buttonStyle(.borderedProminent)
                case .detecting:
                    Button("やり直す") { model.session?.resetDetection() }.buttonStyle(.bordered).tint(.white)
                    Button("撮影を開始") { model.session?.startCapturing() }.buttonStyle(.borderedProminent)
                case .capturing:
                    if model.passDone {
                        Button("もう1周撮る") { model.nextPass() }.buttonStyle(.bordered).tint(.white)
                    }
                    Button("撮影を終える") { model.session?.finish() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.shots < 10)
                default:
                    EmptyView()
                }
            }
            .controlSize(.large)
            .padding(.bottom, 30)
        }
    }

    private var statusView: some View {
        VStack(spacing: 18) {
            switch model.phase {
            case .reconstructing(let p):
                Text("3Dモデルを作成中").font(.title3).bold()
                ProgressView(value: p).frame(width: 220)
                Text("\(Int(p * 100))%　数分かかります。アプリを閉じずにお待ちください。")
                    .font(.footnote).multilineTextAlignment(.center)
                Button("中止") { model.cancel(); dismiss() }.buttonStyle(.bordered)
            case .failed(let msg):
                Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                Text("スキャンに失敗しました").font(.title3).bold()
                Text(msg).font(.footnote).multilineTextAlignment(.center)
                Button("閉じる") { dismiss() }.buttonStyle(.borderedProminent)
            default:
                ProgressView()
                Text("準備中…")
            }
        }
        .foregroundStyle(.white)
        .padding(30)
    }
}

@MainActor
final class CaptureModel: ObservableObject {
    enum Phase: Equatable {
        case ready, detecting, capturing, finishing
        case reconstructing(Double)
        case failed(String)
    }

    @Published var session: ObjectCaptureSession?
    @Published var phase: Phase = .ready
    @Published var passDone = false
    @Published var shots = 0
    @Published var result: FurnitureItem?

    private var baseDir: URL?
    private var imagesDir: URL?
    private var checkpointDir: URL?
    private var photogrammetry: PhotogrammetrySession?
    private var passCount = 1

    var hint: String {
        switch phase {
        case .ready: return "スキャンする家具・家電を画面の中央に入れて「対象を検出する」を押してください"
        case .detecting: return "枠が家具全体を囲んでいるか確認して「撮影を開始」を押してください"
        case .capturing:
            if passDone { return "\(passCount)周目が完了しました。高さを変えてもう1周撮ると精度が上がります" }
            return "家具の周りをゆっくり1周歩いてください（\(passCount)周目）"
        case .finishing: return "保存中…"
        default: return ""
        }
    }

    func start() {
        guard session == nil, case .ready = phase else { return }
        let base = Store.docs.appendingPathComponent("Captures/\(UUID().uuidString)", isDirectory: true)
        let images = base.appendingPathComponent("Images", isDirectory: true)
        let checkpoints = base.appendingPathComponent("Checkpoints", isDirectory: true)
        try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: checkpoints, withIntermediateDirectories: true)
        baseDir = base; imagesDir = images; checkpointDir = checkpoints

        let s = ObjectCaptureSession()
        var cfg = ObjectCaptureSession.Configuration()
        cfg.checkpointDirectory = checkpoints
        cfg.isOverCaptureEnabled = false
        s.start(imagesDirectory: images, configuration: cfg)
        session = s

        Task { [weak self] in
            for await st in s.stateUpdates { self?.handle(st) }
        }
        Task { [weak self] in
            for await done in s.userCompletedScanPassUpdates { self?.passDone = done }
        }
        Task { [weak self] in
            while let self, let cur = self.session {
                self.shots = cur.numberOfShotsTaken
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
    }

    func detect() {
        _ = session?.startDetecting()
    }

    func nextPass() {
        passCount += 1
        passDone = false
        session?.beginNewScanPass()
    }

    func cancel() {
        session?.cancel()
        session = nil
        photogrammetry?.cancel()
        photogrammetry = nil
        if let baseDir { try? FileManager.default.removeItem(at: baseDir) }
    }

    private func handle(_ st: ObjectCaptureSession.CaptureState) {
        switch st {
        case .initializing, .ready: phase = .ready
        case .detecting: phase = .detecting
        case .capturing: phase = .capturing
        case .finishing: phase = .finishing
        case .completed:
            session = nil
            Task { await reconstruct() }
        case .failed(let e):
            session = nil
            phase = .failed(e.localizedDescription)
        @unknown default:
            break
        }
    }

    private func reconstruct() async {
        guard let imagesDir, let checkpointDir else { return }
        phase = .reconstructing(0)
        let fileName = "\(UUID().uuidString).usdz"
        let out = Store.modelsDir.appendingPathComponent(fileName)
        do {
            var cfg = PhotogrammetrySession.Configuration()
            cfg.checkpointDirectory = checkpointDir
            let ps = try PhotogrammetrySession(input: imagesDir, configuration: cfg)
            photogrammetry = ps
            try ps.process(requests: [.modelFile(url: out)])
            for try await o in ps.outputs {
                switch o {
                case .requestProgress(_, fractionComplete: let f):
                    phase = .reconstructing(f)
                case .requestError(_, let e):
                    throw e
                case .processingCancelled:
                    return
                default:
                    break
                }
            }
            photogrammetry = nil
            guard FileManager.default.fileExists(atPath: out.path) else {
                phase = .failed("3Dモデルのファイルが作成されませんでした")
                return
            }
            // できたモデルの大きさ（m）を初期寸法にする
            let e = try Entity.load(contentsOf: out)
            let ext = e.visualBounds(relativeTo: nil).extents
            let w = Double(ext.x), h = Double(ext.y), d = Double(ext.z)
            var item = FurnitureItem(name: "スキャンした家具",
                                     widthCm: (w * 1000).rounded() / 10,
                                     depthCm: (d * 1000).rounded() / 10,
                                     heightCm: (h * 1000).rounded() / 10)
            item.source = .objectScan
            item.modelFile = fileName
            item.nativeWidth = w; item.nativeDepth = d; item.nativeHeight = h
            if let baseDir { try? FileManager.default.removeItem(at: baseDir) }
            result = item
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}
