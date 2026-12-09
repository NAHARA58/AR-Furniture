import SceneKit
import SwiftUI

/// 3D 表示（AR ではないプレビュー）用のノードを作る
@MainActor
enum SceneFactory {
    /// 家具 1 つ分のノード。原点は底面の中心、大きさは登録寸法（m）に合わせる
    static func furnitureNode(_ item: FurnitureItem) -> SCNNode {
        let w = CGFloat(item.widthCm / 100), d = CGFloat(item.depthCm / 100), h = CGFloat(item.heightCm / 100)
        let outer = SCNNode()
        if let url = item.modelURL, let scene = try? SCNScene(url: url, options: nil) {
            let inner = SCNNode()
            for c in scene.rootNode.childNodes { inner.addChildNode(c) }
            let (mn, mx) = inner.boundingBox
            let sx = Float(w) / max(mx.x - mn.x, 0.001)
            let sy = Float(h) / max(mx.y - mn.y, 0.001)
            let sz = Float(d) / max(mx.z - mn.z, 0.001)
            inner.scale = SCNVector3(sx, sy, sz)
            inner.position = SCNVector3(-(mn.x + mx.x) / 2 * sx, -mn.y * sy, -(mn.z + mx.z) / 2 * sz)
            outer.addChildNode(inner)
        } else {
            let box = SCNBox(width: w, height: h, length: d, chamferRadius: min(w, h, d) * 0.04)
            let m = SCNMaterial()
            m.diffuse.contents = item.uiColor
            m.lightingModel = .physicallyBased
            m.roughness.contents = 0.7
            box.materials = [m]
            let n = SCNNode(geometry: box)
            n.position = SCNVector3(0, Float(h) / 2, 0)
            outer.addChildNode(n)
            // 正面（手前側）がわかるように細い帯を付ける
            let front = SCNBox(width: w * 0.9, height: max(h * 0.06, 0.01), length: 0.004, chamferRadius: 0)
            front.firstMaterial?.diffuse.contents = UIColor.white.withAlphaComponent(0.8)
            let fn = SCNNode(geometry: front)
            fn.position = SCNVector3(0, Float(h) * 0.85, Float(d) / 2 + 0.003)
            outer.addChildNode(fn)
        }
        return outer
    }

    /// 床のグリッド（10cm 間隔）
    static func grid(size: Float) -> SCNNode {
        let n = SCNNode()
        let step: Float = 0.1
        let count = Int(size / step)
        let mat = SCNMaterial()
        mat.diffuse.contents = UIColor.gray.withAlphaComponent(0.25)
        mat.lightingModel = .constant
        for i in -count...count {
            let p = Float(i) * step
            let thick: CGFloat = i % 10 == 0 ? 0.004 : 0.0015
            let a = SCNBox(width: CGFloat(size * 2), height: 0.0005, length: thick, chamferRadius: 0)
            a.materials = [mat]
            let an = SCNNode(geometry: a); an.position = SCNVector3(0, 0, p); n.addChildNode(an)
            let b = SCNBox(width: thick, height: 0.0005, length: CGFloat(size * 2), chamferRadius: 0)
            b.materials = [mat]
            let bn = SCNNode(geometry: b); bn.position = SCNVector3(p, 0, 0); n.addChildNode(bn)
        }
        return n
    }

    static func makeCamera(distance: Float, height: Float, target: SCNVector3 = SCNVector3(0, 0, 0)) -> SCNNode {
        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera?.zNear = 0.01
        cam.camera?.zFar = 100
        cam.position = SCNVector3(target.x + distance * 0.6, height, target.z + distance)
        cam.look(at: target)
        return cam
    }

    /// 家具 1 つのプレビュー用シーン
    static func furnitureScene(_ item: FurnitureItem) -> SCNScene {
        let s = SCNScene()
        s.rootNode.addChildNode(furnitureNode(item))
        let maxDim = Float(max(item.widthCm, item.depthCm, item.heightCm) / 100)
        s.rootNode.addChildNode(grid(size: max(1, maxDim)))
        s.rootNode.addChildNode(makeCamera(distance: maxDim * 2.0 + 0.3, height: maxDim * 1.3 + 0.2,
                                           target: SCNVector3(0, Float(item.heightCm / 200), 0)))
        return s
    }

    /// 部屋＋配置した家具のシーン（部屋の中心が原点）
    static func roomScene(_ room: Room, store: Store) -> SCNScene {
        let s = SCNScene()
        let W = Float(room.widthCm / 100), D = Float(room.depthCm / 100), H = Float(room.heightCm / 100)

        let floor = SCNBox(width: CGFloat(W), height: 0.02, length: CGFloat(D), chamferRadius: 0)
        floor.firstMaterial?.diffuse.contents = UIColor(red: 0.85, green: 0.78, blue: 0.68, alpha: 1)
        let fn = SCNNode(geometry: floor); fn.position = SCNVector3(0, -0.01, 0)
        s.rootNode.addChildNode(fn)

        // 壁（半透明）
        let wallMat = SCNMaterial()
        wallMat.diffuse.contents = UIColor(white: 0.95, alpha: 0.35)
        wallMat.isDoubleSided = true
        wallMat.writesToDepthBuffer = false
        let t: Float = 0.05
        let walls: [(CGFloat, CGFloat, SCNVector3)] = [
            (CGFloat(W + 2 * t), CGFloat(t), SCNVector3(0, H / 2, -D / 2 - t / 2)),
            (CGFloat(W + 2 * t), CGFloat(t), SCNVector3(0, H / 2, D / 2 + t / 2)),
            (CGFloat(t), CGFloat(D), SCNVector3(-W / 2 - t / 2, H / 2, 0)),
            (CGFloat(t), CGFloat(D), SCNVector3(W / 2 + t / 2, H / 2, 0)),
        ]
        for (w, l, p) in walls {
            let b = SCNBox(width: w, height: CGFloat(H), length: l, chamferRadius: 0)
            b.materials = [wallMat]
            let n = SCNNode(geometry: b); n.position = p; n.renderingOrder = 10
            s.rootNode.addChildNode(n)
        }

        for p in room.placements {
            guard let item = store.item(p.furnitureID) else { continue }
            let n = furnitureNode(item)
            n.position = SCNVector3(Float(p.xCm / 100) - W / 2, 0, Float(p.zCm / 100) - D / 2)
            n.eulerAngles.y = -Float(p.angleDeg) * .pi / 180
            s.rootNode.addChildNode(n)
        }

        let maxDim = max(W, D)
        s.rootNode.addChildNode(makeCamera(distance: maxDim * 1.1, height: maxDim * 1.2 + H * 0.5))
        return s
    }
}

/// SceneKit のシーンを表示する（1 本指で回転、2 本指で移動・ズーム）
struct SceneView3D: UIViewRepresentable {
    let scene: SCNScene

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.allowsCameraControl = true
        v.autoenablesDefaultLighting = true
        v.antialiasingMode = .multisampling4X
        v.backgroundColor = .secondarySystemBackground
        v.scene = scene
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        if v.scene !== scene {
            // カメラ位置は保ったまま中身だけ差し替える
            let pov = v.pointOfView?.clone()
            v.scene = scene
            if let pov, context.coordinator.hasScene {
                scene.rootNode.addChildNode(pov)
                v.pointOfView = pov
            }
        }
        context.coordinator.hasScene = true
    }

    func makeCoordinator() -> Coord { Coord() }
    final class Coord { var hasScene = false }
}
