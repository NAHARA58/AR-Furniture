import SwiftUI
import RealityKit
import SceneKit

struct FurnitureListView: View {
    @EnvironmentObject var store: Store
    @State private var showCapture = false
    @State private var newItemID: UUID?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showCapture = true
                    } label: {
                        Label("家具・家電をスキャンして追加", systemImage: "camera.viewfinder")
                    }
                    .disabled(!ObjectCaptureSession.isSupported)
                    if !ObjectCaptureSession.isSupported {
                        Text("この iPhone は 3D スキャンに対応していません（LiDAR 搭載の Pro モデルが必要です）。寸法を入力して追加できます。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button {
                        let item = FurnitureItem(name: "新しい家具", widthCm: 60, depthCm: 40, heightCm: 70)
                        store.furniture.append(item)
                        newItemID = item.id
                    } label: {
                        Label("寸法を入力して追加", systemImage: "ruler")
                    }
                }
                Section("登録した家具") {
                    ForEach($store.furniture) { $item in
                        NavigationLink(value: item.id) {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(item.color)
                                    .frame(width: 34, height: 34)
                                    .overlay {
                                        Image(systemName: item.modelURL != nil ? "cube.fill" : "shippingbox")
                                            .foregroundStyle(.white)
                                    }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                    Text(item.sizeText).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete { idx in
                        for i in idx.map({ store.furniture[$0].id }) { store.deleteFurniture(i) }
                    }
                }
            }
            .navigationTitle("家具")
            .navigationDestination(for: UUID.self) { id in
                if let i = store.furniture.firstIndex(where: { $0.id == id }) {
                    FurnitureEditView(item: $store.furniture[i])
                }
            }
            .navigationDestination(item: $newItemID) { id in
                if let i = store.furniture.firstIndex(where: { $0.id == id }) {
                    FurnitureEditView(item: $store.furniture[i])
                }
            }
            .fullScreenCover(isPresented: $showCapture) {
                ObjectCaptureFlow { newItem in
                    store.furniture.append(newItem)
                    newItemID = newItem.id
                }
            }
        }
    }
}

struct FurnitureEditView: View {
    @Binding var item: FurnitureItem
    @State private var keepRatio = false
    @State private var scene = SCNSceneHolder()

    var body: some View {
        Form {
            Section {
                SceneView3D(scene: scene.scene)
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
            } footer: {
                Text("1本指で回転、2本指でズーム・移動。グリッドは 10cm 間隔です。")
            }
            Section("名前") {
                TextField("名前", text: $item.name)
            }
            Section {
                CmField(label: "横（幅）", value: ratioBinding(\.widthCm))
                CmField(label: "縦（奥行き）", value: ratioBinding(\.depthCm))
                CmField(label: "高さ", value: ratioBinding(\.heightCm))
                Toggle("縦横比を固定", isOn: $keepRatio)
                if let w = item.nativeWidth, let d = item.nativeDepth, let h = item.nativeHeight {
                    Button("スキャン時の寸法に戻す") {
                        item.widthCm = (w * 1000).rounded() / 10
                        item.depthCm = (d * 1000).rounded() / 10
                        item.heightCm = (h * 1000).rounded() / 10
                    }
                }
            } header: {
                Text("寸法")
            } footer: {
                Text("寸法の出どころ：\(item.source.label)。スキャンの値には数 cm の誤差があるため、メジャーで測った値に直すのがおすすめです。")
            }
            if item.modelURL == nil {
                Section("色") {
                    Slider(value: $item.hue, in: 0...1) {
                        Text("色")
                    }
                    .tint(item.color)
                }
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneButton()
        .onAppear { scene.update(item) }
        .onChange(of: item) { _, new in scene.update(new) }
    }

    /// 「縦横比を固定」のときは、1 つの値を変えると他の 2 つも同じ比率で変える
    private func ratioBinding(_ kp: WritableKeyPath<FurnitureItem, Double>) -> Binding<Double> {
        Binding(
            get: { item[keyPath: kp] },
            set: { newValue in
                let v = max(newValue, 1)
                let old = item[keyPath: kp]
                if keepRatio, old > 0 {
                    let r = v / old
                    for k in [\FurnitureItem.widthCm, \.depthCm, \.heightCm] where k != kp {
                        item[keyPath: k] = (item[keyPath: k] * r * 10).rounded() / 10
                    }
                }
                item[keyPath: kp] = v
            })
    }
}

/// プレビューのシーンを寸法が変わったときだけ作り直すための入れ物
struct SCNSceneHolder {
    var scene = SCNScene()
    private var lastItem: FurnitureItem?

    @MainActor mutating func update(_ item: FurnitureItem) {
        guard item.widthCm != lastItem?.widthCm || item.depthCm != lastItem?.depthCm ||
              item.heightCm != lastItem?.heightCm || item.hue != lastItem?.hue ||
              item.modelFile != lastItem?.modelFile else { return }
        lastItem = item
        scene = SceneFactory.furnitureScene(item)
    }
}
