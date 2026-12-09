import SwiftUI

@main
struct ARFurnitureApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup {
            TabView {
                FurnitureListView()
                    .tabItem { Label("家具", systemImage: "sofa") }
                RoomListView()
                    .tabItem { Label("部屋", systemImage: "square.split.bottomrightquarter") }
                ARPlacementScreen()
                    .tabItem { Label("AR配置", systemImage: "arkit") }
            }
            .environmentObject(store)
        }
    }
}

/// cm 単位の数値入力欄（横・縦・高さで共通）
struct CmField: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, value: $value, format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
                .textFieldStyle(.roundedBorder)
            Text("cm").foregroundStyle(.secondary)
        }
    }
}

extension View {
    /// キーボードに「完了」ボタンを付ける（数字キーボードには閉じるボタンがないため）
    func keyboardDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完了") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }
}
