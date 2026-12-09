import SwiftUI
import SceneKit
import RoomPlan

struct RoomListView: View {
    @EnvironmentObject var store: Store
    @State private var showScan = false
    @State private var openID: UUID?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showScan = true
                    } label: {
                        Label("部屋をスキャンして追加", systemImage: "camera.metering.matrix")
                    }
                    .disabled(!RoomCaptureSession.isSupported)
                    if !RoomCaptureSession.isSupported {
                        Text("この iPhone は部屋のスキャンに対応していません（LiDAR 搭載の Pro モデルが必要です）。寸法を入力して追加できます。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button {
                        let r = Room(name: "新しい部屋", widthCm: 270, depthCm: 360, heightCm: 240)
                        store.rooms.append(r)
                        openID = r.id
                    } label: {
                        Label("寸法を入力して追加", systemImage: "ruler")
                    }
                }
                Section("登録した部屋") {
                    ForEach(store.rooms) { room in
                        NavigationLink(value: room.id) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(room.name)
                                Text(room.sizeText).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { store.rooms.remove(atOffsets: $0) }
                }
            }
            .navigationTitle("部屋")
            .navigationDestination(for: UUID.self) { id in RoomDetailView(roomID: id) }
            .navigationDestination(item: $openID) { id in RoomDetailView(roomID: id, openSettings: true) }
            .fullScreenCover(isPresented: $showScan) {
                RoomScanView { room in
                    store.rooms.append(room)
                    openID = room.id
                }
            }
        }
    }
}

/// 部屋の中に家具を並べる画面（平面図／3D）
struct RoomDetailView: View {
    @EnvironmentObject var store: Store
    let roomID: UUID
    var openSettings = false

    @State private var mode = 0
    @State private var selected: UUID?
    @State private var showSettings = false
    @State private var scene = SCNScene()

    private var index: Int? { store.rooms.firstIndex { $0.id == roomID } }

    var body: some View {
        if let i = index {
            content(i)
        } else {
            Text("この部屋は削除されました")
        }
    }

    @ViewBuilder
    private func content(_ i: Int) -> some View {
        let room = store.rooms[i]
        VStack(spacing: 0) {
            Picker("表示", selection: $mode) {
                Text("平面図").tag(0)
                Text("3D").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal).padding(.vertical, 8)

            if mode == 0 {
                FloorPlanView(room: $store.rooms[i], selected: $selected)
                selectionBar(i)
            } else {
                SceneView3D(scene: scene)
                    .onAppear { scene = SceneFactory.roomScene(room, store: store) }
                    .onChange(of: room) { _, r in scene = SceneFactory.roomScene(r, store: store) }
                Text("1本指で回転、2本指でズーム・移動").font(.caption).foregroundStyle(.secondary).padding(8)
            }
        }
        .navigationTitle(room.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if store.furniture.isEmpty {
                        Text("家具タブで家具を登録してください")
                    }
                    ForEach(store.furniture) { f in
                        Button("\(f.name)（\(f.sizeText)）") {
                            let p = Placement(furnitureID: f.id, xCm: room.widthCm / 2, zCm: room.depthCm / 2)
                            store.rooms[i].placements.append(p)
                            selected = p.id
                            mode = 0
                        }
                    }
                } label: {
                    Label("家具を置く", systemImage: "plus")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "ruler") }
            }
        }
        .sheet(isPresented: $showSettings) {
            RoomSettingsView(room: $store.rooms[i])
        }
        .onAppear { if openSettings && room.placements.isEmpty && !room.scanned { showSettings = true } }
    }

    /// 選択中の家具の情報と操作ボタン
    @ViewBuilder
    private func selectionBar(_ i: Int) -> some View {
        let room = store.rooms[i]
        if let sid = selected, let pi = room.placements.firstIndex(where: { $0.id == sid }),
           let item = store.item(room.placements[pi].furnitureID) {
            let p = room.placements[pi]
            let gap = FloorGeometry.wallGaps(p, item: item, room: room)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(item.name).font(.headline)
                    Text(item.sizeText).font(.caption).foregroundStyle(.secondary)
                }
                Text("壁まで　左 \(FurnitureItem.fmt(gap.left))・右 \(FurnitureItem.fmt(gap.right))・奥 \(FurnitureItem.fmt(gap.top))・手前 \(FurnitureItem.fmt(gap.bottom)) cm")
                    .font(.caption).monospacedDigit()
                    .foregroundStyle(min(gap.left, gap.right, gap.top, gap.bottom) < 0 ? .red : .primary)
                HStack {
                    Button { rotate(i, pi, -15) } label: { Image(systemName: "rotate.left") }
                    Button { rotate(i, pi, 15) } label: { Image(systemName: "rotate.right") }
                    Button("90°") { rotate(i, pi, 90) }
                    Text("\(Int(p.angleDeg))°").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) {
                        store.rooms[i].placements.remove(at: pi)
                        selected = nil
                    } label: { Image(systemName: "trash") }
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .background(.bar)
        } else {
            Text("右上の ＋ で家具を置き、ドラッグで動かせます。赤色は壁や他の家具と重なっています。")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding().background(.bar)
        }
    }

    private func rotate(_ i: Int, _ pi: Int, _ deg: Double) {
        var a = store.rooms[i].placements[pi].angleDeg + deg
        a = a.truncatingRemainder(dividingBy: 360)
        if a < 0 { a += 360 }
        store.rooms[i].placements[pi].angleDeg = a
    }
}

/// 部屋の名前・寸法の設定と、スキャンで検出した家具の取り込み
struct RoomSettingsView: View {
    @EnvironmentObject var store: Store
    @Binding var room: Room
    @Environment(\.dismiss) private var dismiss
    @State private var imported: Set<UUID> = []

    var body: some View {
        NavigationStack {
            Form {
                Section("名前") { TextField("名前", text: $room.name) }
                Section {
                    CmField(label: "横", value: clamped(\.widthCm))
                    CmField(label: "縦", value: clamped(\.depthCm))
                    CmField(label: "高さ", value: clamped(\.heightCm))
                } header: {
                    Text("部屋の寸法")
                } footer: {
                    Text(room.scanned ? "スキャンの値には数 cm の誤差があります。メジャーで測った値に直せます。" : "メジャーで測った内寸を入力してください。")
                }
                if !room.detected.isEmpty {
                    Section {
                        ForEach(room.detected) { o in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(o.name)
                                    Text("横\(FurnitureItem.fmt(o.widthCm)) × 縦\(FurnitureItem.fmt(o.depthCm)) × 高さ\(FurnitureItem.fmt(o.heightCm)) cm")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if imported.contains(o.id) {
                                    Image(systemName: "checkmark").foregroundStyle(.green)
                                } else {
                                    Button("家具に追加") {
                                        var f = FurnitureItem(name: o.name, widthCm: o.widthCm, depthCm: o.depthCm, heightCm: o.heightCm)
                                        f.source = .roomScan
                                        store.furniture.append(f)
                                        imported.insert(o.id)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    } header: {
                        Text("スキャンで見つかった家具")
                    } footer: {
                        Text("今の部屋をスキャンした場合、ここから家具リストにまとめて登録できます。")
                    }
                }
            }
            .navigationTitle("部屋の設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } } }
            .keyboardDoneButton()
        }
        .presentationDetents([.medium, .large])
    }

    private func clamped(_ kp: WritableKeyPath<Room, Double>) -> Binding<Double> {
        Binding(get: { room[keyPath: kp] }, set: { room[keyPath: kp] = max($0, 10) })
    }
}

// MARK: - 平面図

@MainActor
enum FloorGeometry {
    /// 上から見た家具の四隅（cm、部屋座標）
    static func corners(_ p: Placement, item: FurnitureItem) -> [CGPoint] {
        let a = p.angleDeg * .pi / 180
        let c = cos(a), s = sin(a)
        let hw = item.widthCm / 2, hd = item.depthCm / 2
        let local: [(Double, Double)] = [(-hw, -hd), (hw, -hd), (hw, hd), (-hw, hd)]
        var out: [CGPoint] = []
        for (x, y) in local {
            let px: Double = p.xCm + x * c - y * s
            let py: Double = p.zCm + x * s + y * c
            out.append(CGPoint(x: px, y: py))
        }
        return out
    }

    /// 壁までの距離（マイナスははみ出し）
    static func wallGaps(_ p: Placement, item: FurnitureItem, room: Room) -> (left: Double, right: Double, top: Double, bottom: Double) {
        let cs = corners(p, item: item)
        let minX = cs.map(\.x).min()!, maxX = cs.map(\.x).max()!
        let minY = cs.map(\.y).min()!, maxY = cs.map(\.y).max()!
        let r: (Double) -> Double = { ($0 * 10).rounded() / 10 }
        return (r(minX), r(room.widthCm - maxX), r(minY), r(room.depthCm - maxY))
    }

    /// 2 つの四角形が重なっているか（分離軸判定）
    static func overlaps(_ a: [CGPoint], _ b: [CGPoint]) -> Bool {
        for poly in [a, b] {
            for i in 0..<4 {
                let p1 = poly[i], p2 = poly[(i + 1) % 4]
                let axis = CGPoint(x: -(p2.y - p1.y), y: p2.x - p1.x)
                let pa = a.map { $0.x * axis.x + $0.y * axis.y }
                let pb = b.map { $0.x * axis.x + $0.y * axis.y }
                // 0.5cm までの接触は重なりとみなさない
                let len = max(hypot(axis.x, axis.y), 0.0001)
                if pa.max()! <= pb.min()! + 0.5 * len || pb.max()! <= pa.min()! + 0.5 * len { return false }
            }
        }
        return true
    }

    /// 壁からはみ出しているか、他の家具と重なっている配置の ID
    static func conflicts(room: Room, store: Store) -> Set<UUID> {
        var out = Set<UUID>()
        let items: [(Placement, [CGPoint])] = room.placements.compactMap { p in
            guard let it = store.item(p.furnitureID) else { return nil }
            return (p, corners(p, item: it))
        }
        for (p, cs) in items {
            if cs.contains(where: { $0.x < -0.5 || $0.y < -0.5 || $0.x > room.widthCm + 0.5 || $0.y > room.depthCm + 0.5 }) {
                out.insert(p.id)
            }
        }
        for i in items.indices {
            for j in items.indices where j > i {
                if overlaps(items[i].1, items[j].1) {
                    out.insert(items[i].0.id); out.insert(items[j].0.id)
                }
            }
        }
        return out
    }
}

struct FloorPlanView: View {
    @EnvironmentObject var store: Store
    @Binding var room: Room
    @Binding var selected: UUID?
    @State private var dragStart: [UUID: CGPoint] = [:]

    var body: some View {
        GeometryReader { geo in
            let pad: CGFloat = 34
            let scale = min((geo.size.width - pad * 2) / room.widthCm, (geo.size.height - pad * 2) / room.depthCm)
            let w = room.widthCm * scale, h = room.depthCm * scale
            let ox = (geo.size.width - w) / 2, oy = (geo.size.height - h) / 2
            let bad = FloorGeometry.conflicts(room: room, store: store)

            ZStack(alignment: .topLeading) {
                Color(.secondarySystemBackground)
                    .contentShape(Rectangle())
                    .onTapGesture { selected = nil }

                // 床と 50cm グリッド
                Path { path in
                    var x: Double = 50
                    while x < room.widthCm { path.move(to: CGPoint(x: ox + x * scale, y: oy)); path.addLine(to: CGPoint(x: ox + x * scale, y: oy + h)); x += 50 }
                    var y: Double = 50
                    while y < room.depthCm { path.move(to: CGPoint(x: ox, y: oy + y * scale)); path.addLine(to: CGPoint(x: ox + w, y: oy + y * scale)); y += 50 }
                }
                .stroke(Color.gray.opacity(0.25), lineWidth: 0.5)
                .background(
                    Rectangle().fill(Color(red: 0.93, green: 0.89, blue: 0.83))
                        .frame(width: w, height: h).offset(x: ox, y: oy),
                    alignment: .topLeading)
                .allowsHitTesting(false)
                Rectangle()
                    .stroke(Color.primary, lineWidth: 3)
                    .frame(width: w, height: h)
                    .offset(x: ox, y: oy)
                    .allowsHitTesting(false)

                // 寸法の表示
                Text("横 \(FurnitureItem.fmt(room.widthCm)) cm")
                    .font(.caption2).foregroundStyle(.secondary)
                    .position(x: ox + w / 2, y: oy - 12)
                Text("縦 \(FurnitureItem.fmt(room.depthCm)) cm")
                    .font(.caption2).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(-90))
                    .position(x: ox - 14, y: oy + h / 2)

                ForEach(room.placements) { p in
                    if let item = store.item(p.furnitureID) {
                        piece(p, item: item, scale: scale, ox: ox, oy: oy,
                              isBad: bad.contains(p.id), isSelected: selected == p.id)
                    }
                }
            }
        }
    }

    private func piece(_ p: Placement, item: FurnitureItem, scale: CGFloat, ox: CGFloat, oy: CGFloat,
                       isBad: Bool, isSelected: Bool) -> some View {
        let w = item.widthCm * scale, d = item.depthCm * scale
        return ZStack(alignment: .bottom) {
            Rectangle().fill((isBad ? Color.red : item.color).opacity(0.75))
            Rectangle().stroke(isSelected ? Color.accentColor : Color.black.opacity(0.5), lineWidth: isSelected ? 3 : 1)
            // 手前（正面）側の印
            Rectangle().fill(Color.white.opacity(0.9)).frame(width: w * 0.7, height: max(2, min(4, d * 0.08)))
                .padding(.bottom, 2)
            Text(item.name)
                .font(.system(size: max(8, min(12, w / 6))))
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: w, height: d)
        .rotationEffect(.degrees(p.angleDeg))
        .position(x: ox + p.xCm * scale, y: oy + p.zCm * scale)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    selected = p.id
                    guard let idx = room.placements.firstIndex(where: { $0.id == p.id }) else { return }
                    let start = dragStart[p.id] ?? CGPoint(x: room.placements[idx].xCm, y: room.placements[idx].zCm)
                    if dragStart[p.id] == nil { dragStart[p.id] = start }
                    // 1cm 単位で動かす
                    room.placements[idx].xCm = (start.x + g.translation.width / scale).rounded()
                    room.placements[idx].zCm = (start.y + g.translation.height / scale).rounded()
                }
                .onEnded { _ in dragStart[p.id] = nil }
        )
    }
}
