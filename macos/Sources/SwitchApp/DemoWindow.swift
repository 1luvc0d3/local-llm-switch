import SwiftUI

/// The pointer the demo recorder moves between controls.
@MainActor
public final class DemoPointer: ObservableObject {
    @Published public var target: String?
    @Published public var clicks = 0
    @Published public var visible = false
    public init() {}
}

/// The app's real ContentView in a drawn window frame, with a pointer on top. Used only by the demo recorder.
public struct DemoWindow: View {
    @ObservedObject var state: AppState
    @ObservedObject var pointer: DemoPointer
    let size: CGSize

    public init(state: AppState, pointer: DemoPointer, size: CGSize) {
        self.state = state; self.pointer = pointer; self.size = size
    }

    public var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Local LLM Switch").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.78, blue: 0.25)], id: \.self) {
                        Circle().fill($0).frame(width: 12, height: 12)
                    }
                    Spacer()
                }
                .padding(.leading, 14)
            }
            .frame(height: 32)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            ContentView().environmentObject(state)
        }
        .frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlayPreferenceValue(DemoTargetKey.self) { anchors in
            GeometryReader { g in
                let point: CGPoint = {
                    guard let id = pointer.target, let a = anchors[id] else { return CGPoint(x: size.width * 0.62, y: size.height * 0.55) }
                    let r = g[a]
                    return CGPoint(x: r.midX + min(14, r.width / 4), y: r.midY + 4)
                }()
                ZStack(alignment: .topLeading) {
                    ClickRipple(count: pointer.clicks).position(point)
                    PointerShape()
                        .fill(.white)
                        .overlay(PointerShape().stroke(.black, lineWidth: 1.2))
                        .frame(width: 18, height: 26)
                        .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
                        .position(x: point.x + 7, y: point.y + 11)
                }
                .opacity(pointer.visible ? 1 : 0)
                .animation(.easeInOut(duration: 0.7), value: pointer.target)
                .animation(.easeInOut(duration: 0.3), value: pointer.visible)
            }
        }
    }
}

private struct ClickRipple: View {
    let count: Int
    @State private var scale: CGFloat = 0.2
    @State private var alpha: Double = 0
    var body: some View {
        Circle().stroke(Color(red: 0.31, green: 0.70, blue: 0.91), lineWidth: 3)
            .frame(width: 44, height: 44)
            .scaleEffect(scale).opacity(alpha)
            .onChange(of: count) {
                scale = 0.2; alpha = 0.9
                withAnimation(.easeOut(duration: 0.45)) { scale = 1.2; alpha = 0 }
            }
    }
}

/// A macOS-style arrow pointer.
private struct PointerShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: 0, y: h * 0.82))
        p.addLine(to: CGPoint(x: w * 0.27, y: h * 0.62))
        p.addLine(to: CGPoint(x: w * 0.47, y: h))
        p.addLine(to: CGPoint(x: w * 0.64, y: h * 0.93))
        p.addLine(to: CGPoint(x: w * 0.45, y: h * 0.56))
        p.addLine(to: CGPoint(x: w, y: h * 0.56))
        p.closeSubpath()
        return p.offsetBy(dx: r.minX, dy: r.minY)
    }
}
