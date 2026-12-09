import SwiftUI
import RealityKit
import ARKit

/// カメラに映した空間に家具を実寸で置く画面
struct ARPlacementScreen: View {
    @EnvironmentObject var store: Store
    @StateObject private var ar = ARModel()

    var body: some View {
        ZStack {
            ARViewContainer(ar: ar).ignoresSafeArea(edges: .top)
            VStack {
                Text(ar.message)
                    .font(.footnote).multilineTextAlignment(.center)
                    .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.top, 8)
                Spacer()
                if let sel = ar.selectedPlaced, let item = store.item(sel.furnitureID) {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(item.name).font(.headline)
                            Text(item.sizeText).font(.caption)
                        }
                        Spacer()
                        Button { ar.rotateSelected(90) } label: { Image(systemName: "rotate.right") }
                        Button(role: .destructive) { ar.removeSelected() } label: { Image(systemName: "trash") }
                    }
                    .buttonStyle(.bordered)
                    .padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.furniture) { f in
                            Button {
                                ar.toPlace = ar.toPlace?.id == f.id ? nil : f
                            } label: {
                                VStack(spacing: 2) {
                                    Text(f.name).font(.caption).bold().lineLimit(1)
                                    Text("\(FurnitureItem.fmt(f.widthCm))×\(FurnitureItem.fmt(f.depthCm))×\(FurnitureItem.fmt(f.heightCm))")
                                        .font(.caption2)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(ar.toPlace?.id == f.id ? Color.accentColor : Color(.systemBackground).opacity(0.85),
                                            in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(ar.toPlace?.id == f.id ? .white : .primary)
                            }
                        }
                        if !ar.placedIDs.isEmpty {
                            Button("全部消す", role: .destructive) { ar.removeAll() }
                                .buttonStyle(.bordered)
                        }
                    }
                    .padding(.horizontal)
                }
                .padding(.bottom, 8)
            }
        }
        .onAppear { ar.store = store }
    }
}

struct ARViewContainer: UIViewRepresentable {
    let ar: ARModel
    func makeUIView(context: Context) -> ARView { ar.makeView() }
    func updateUIView(_ uiView: ARView, context: Context) {}
}

@MainActor
final class ARModel: NSObject, ObservableObject {
    struct Placed: Equatable { let entityID: UInt64; let furnitureID: UUID }

    @Published var toPlace: FurnitureItem? { didSet { updateMessage() } }
    @Published var selectedPlaced: Placed?
    @Published var placedIDs: [UInt64] = []
    @Published var message = "床を映しながら iPhone をゆっくり動かしてください"
    weak var store: Store?

    private var arView: ARView?
    private var roots: [UInt64: (entity: ModelEntity, furnitureID: UUID)] = [:]

    func makeView() -> ARView {
        let v = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        let cfg = ARWorldTrackingConfiguration()
        cfg.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            // LiDAR 搭載機：実物の陰に家具が隠れるようにする
            cfg.sceneReconstruction = .mesh
            v.environment.sceneUnderstanding.options.insert(.occlusion)
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
            cfg.frameSemantics.insert(.personSegmentationWithDepth)
        }
        cfg.environmentTexturing = .automatic
        v.session.run(cfg)

        let coaching = ARCoachingOverlayView()
        coaching.session = v.session
        coaching.goal = .horizontalPlane
        coaching.activatesAutomatically = true
        coaching.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.addSubview(coaching)

        v.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        arView = v
        updateMessage()
        return v
    }

    private func updateMessage() {
        if let f = toPlace {
            message = "床をタップすると「\(f.name)」を実寸で置きます"
        } else if roots.isEmpty {
            message = "下の一覧から家具を選んで、床をタップしてください"
        } else {
            message = "家具をタップで選択、1本指で移動、2本指で回転できます"
        }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard let v = arView else { return }
        let pt = g.location(in: v)
        // 置いてある家具をタップした場合は選択
        if let hit = v.entity(at: pt), let root = rootOf(hit) {
            select(root)
            return
        }
        guard let item = toPlace else {
            selectedPlaced = nil
            return
        }
        guard let r = v.raycast(from: pt, allowing: .estimatedPlane, alignment: .horizontal).first else {
            message = "床が見つかりません。床を映しながら少し動かしてください"
            return
        }
        place(item, at: r.worldTransform, in: v)
    }

    private func rootOf(_ e: Entity) -> ModelEntity? {
        var cur: Entity? = e
        while let c = cur {
            if let m = c as? ModelEntity, roots[m.id] != nil { return m }
            cur = c.parent
        }
        return nil
    }

    private func select(_ root: ModelEntity) {
        guard let info = roots[root.id] else { return }
        selectedPlaced = Placed(entityID: root.id, furnitureID: info.furnitureID)
    }

    private func place(_ item: FurnitureItem, at transform: simd_float4x4, in v: ARView) {
        let root = Self.makeEntity(item)
        let anchor = AnchorEntity(world: SIMD3<Float>(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z))
        // カメラの方に正面を向ける
        if let cam = v.session.currentFrame?.camera.transform {
            let dx = cam.columns.3.x - transform.columns.3.x
            let dz = cam.columns.3.z - transform.columns.3.z
            root.orientation = simd_quatf(angle: atan2(dx, dz), axis: [0, 1, 0])
        }
        anchor.addChild(root)
        v.scene.addAnchor(anchor)
        v.installGestures([.translation, .rotation], for: root)
        roots[root.id] = (root, item.id)
        placedIDs.append(root.id)
        select(root)
        toPlace = nil
        updateMessage()
    }

    func rotateSelected(_ deg: Float) {
        guard let s = selectedPlaced, let r = roots[s.entityID]?.entity else { return }
        r.orientation = simd_quatf(angle: deg * .pi / 180, axis: [0, 1, 0]) * r.orientation
    }

    func removeSelected() {
        guard let s = selectedPlaced, let r = roots[s.entityID]?.entity else { return }
        if let a = r.anchor { arView?.scene.removeAnchor(a) }
        roots[s.entityID] = nil
        placedIDs.removeAll { $0 == s.entityID }
        selectedPlaced = nil
        updateMessage()
    }

    func removeAll() {
        for (_, r) in roots { if let a = r.entity.anchor { arView?.scene.removeAnchor(a) } }
        roots.removeAll()
        placedIDs.removeAll()
        selectedPlaced = nil
        updateMessage()
    }

    /// 家具の 3D 表示を作る。原点は底面の中心、寸法は登録値（cm → m）
    static func makeEntity(_ item: FurnitureItem) -> ModelEntity {
        let w = Float(item.widthCm / 100), d = Float(item.depthCm / 100), h = Float(item.heightCm / 100)
        let root = ModelEntity()
        if let url = item.modelURL, let model = try? Entity.load(contentsOf: url) {
            let b = model.visualBounds(relativeTo: nil)
            let ext = b.extents
            let s = SIMD3<Float>(w / max(ext.x, 0.001), h / max(ext.y, 0.001), d / max(ext.z, 0.001))
            model.scale = s
            model.position = SIMD3<Float>(-b.center.x * s.x, -b.min.y * s.y, -b.center.z * s.z)
            root.addChild(model)
        } else {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: item.uiColor)
            m.roughness = 0.6
            m.blending = .transparent(opacity: 0.8)
            let box = ModelEntity(mesh: .generateBox(width: w, height: h, depth: d, cornerRadius: min(w, h, d) * 0.04),
                                  materials: [m])
            box.position = [0, h / 2, 0]
            root.addChild(box)
            // 正面の印
            let front = ModelEntity(mesh: .generateBox(width: w * 0.9, height: max(h * 0.06, 0.01), depth: 0.004),
                                    materials: [UnlitMaterial(color: .white)])
            front.position = [0, h * 0.85, d / 2 + 0.003]
            root.addChild(front)
        }
        root.collision = CollisionComponent(shapes: [ShapeResource.generateBox(width: w, height: h, depth: d)
            .offsetBy(translation: [0, h / 2, 0])])
        return root
    }
}
