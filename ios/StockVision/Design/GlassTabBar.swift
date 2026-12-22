import SwiftUI
import UIKit

// The floating glass bar of all three apps. A drop of glass sits on the open tab: hold it and it swells, drag it and it pulls
// itself along like something liquid and magnifies what is under it, let go and it settles on the nearest tab.

private struct TabBarSpaceKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    /// How much room every scrolling screen leaves at its end, so nothing stays hidden below the bar.
    var tabBarSpace: CGFloat { get { self[TabBarSpaceKey.self] } set { self[TabBarSpaceKey.self] = newValue } }
}
struct TabBarRoom: ViewModifier {
    @Environment(\.tabBarSpace) private var space
    func body(content: Content) -> some View { content.safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: space).allowsHitTesting(false) } }
}
extension View {
    /// Outermost modifier of sheets and full-screen pages: they cover the bar, so they need no room for it.
    func modalRoot() -> some View { environment(\.tabBarSpace, 0).preferredColorScheme(.dark) }
}

struct GlassTab<ID: Hashable>: Identifiable { let id: ID; let title: String; let icon: String; var badge = false }

enum GlassBar {
    static let height: CGFloat = 64
    /// Phones with a home indicator have free space below; the bar moves down into it.
    @MainActor static var lift: CGFloat { (UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets.bottom }.first ?? 0) > 0 ? -12 : 8 }
    @MainActor static var space: CGFloat { height + lift + 26 }
}

extension View {
    func glassTabBar<ID: Hashable>(_ tabs: [GlassTab<ID>], selection: Binding<ID>, onReselect: @escaping (ID) -> Void = { _ in }) -> some View {
        ZStack(alignment: .bottom) {
            environment(\.tabBarSpace, GlassBar.space)
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [SV.bg.opacity(0), SV.bg.opacity(0.85)], startPoint: .top, endPoint: .bottom).frame(height: 96).ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
                GlassTabBar(tabs: tabs, selection: selection, onReselect: onReselect).frame(height: GlassBar.height).frame(maxWidth: 520).padding(.horizontal, 14).padding(.bottom, GlassBar.lift)
            }.ignoresSafeArea(.keyboard, edges: .bottom)
        }
    }
}

/// Position and shape of the drop. Three small springs: the front follows the finger, the back follows the front, the size follows the touch.
@MainActor
private final class GlassDrop: ObservableObject {
    @Published private(set) var running = false
    private(set) var head: CGFloat = 0, tail: CGFloat = 0, press: CGFloat = 0
    private var headSpeed: CGFloat = 0, tailSpeed: CGFloat = 0, pressSpeed: CGFloat = 0
    private var target: CGFloat = 0, held = false, last: Date?

    func place(_ x: CGFloat) { head = x; tail = x; target = x; headSpeed = 0; tailSpeed = 0; wake() }
    func move(to x: CGFloat, held: Bool) { target = x; self.held = held; if UIAccessibility.isReduceMotionEnabled { head = x; tail = x }; wake() }
    private func wake() { if !running { last = nil; running = true } }

    func step(_ now: Date) {
        guard running else { return }
        let passed: Double = last.map { now.timeIntervalSince($0) } ?? 1.0 / 60
        let time = CGFloat(min(1.0 / 30, max(0, passed)) / 2)
        last = now
        for _ in 0..<2 {
            spring(&head, &headSpeed, target, held ? 850 : 300, held ? 48 : 23, time)
            spring(&tail, &tailSpeed, head, 210, 23, time)
            spring(&press, &pressSpeed, held ? 1 : 0, 360, 21, time)
        }
        guard !held, abs(head - target) < 0.2, abs(tail - target) < 0.2, abs(press) < 0.004, abs(headSpeed) < 2, abs(tailSpeed) < 2 else { return }
        head = target; tail = target; press = 0; headSpeed = 0; tailSpeed = 0; pressSpeed = 0
        Task { if !self.held, self.head == self.target { self.running = false } }          // not while a view is being drawn
    }
    private func spring(_ value: inout CGFloat, _ speed: inout CGFloat, _ to: CGFloat, _ stiffness: CGFloat, _ damping: CGFloat, _ time: CGFloat) {
        speed += ((to - value) * stiffness - speed * damping) * time
        value += speed * time
    }
}

/// A capsule at rest. While it moves, the front stays big and the back is drawn out thin behind it.
private struct GooShape: Shape {
    var head: CGFloat, tail: CGFloat, width: CGFloat, height: CGFloat
    func path(in rect: CGRect) -> Path {
        let way = tail > head ? CGFloat(-1) : 1, gap = min(abs(head - tail), width * 1.5), pull = min(1, gap / width), y = rect.midY
        let big = height / 2 * (1 + 0.03 * pull), small = height / 2 * (1 - 0.42 * pull), front = max(big, width / 2) - big, back = max(small, width / 2) - small
        func p(_ x: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: head + way * x, y: y + dy) }          // x counts from the middle of the front, in the direction of travel
        let left = -gap - back, right = front, bend = (right - left) * 0.5, k: CGFloat = 0.5523
        var path = Path()
        path.move(to: p(left, -small))
        path.addCurve(to: p(right, -big), control1: p(left + bend * 1.1, -small), control2: p(right - bend * 0.7, -big))
        path.addCurve(to: p(right + big, 0), control1: p(right + big * k, -big), control2: p(right + big, -big * k))
        path.addCurve(to: p(right, big), control1: p(right + big, big * k), control2: p(right + big * k, big))
        path.addCurve(to: p(left, small), control1: p(right - bend * 0.7, big), control2: p(left + bend * 1.1, small))
        path.addCurve(to: p(left - small, 0), control1: p(left - small * k, small), control2: p(left - small, small * k))
        path.addCurve(to: p(left, -small), control1: p(left - small, -small * k), control2: p(left - small * k, -small))
        path.closeSubpath()
        return path
    }
}

struct GlassTabBar<ID: Hashable>: View {
    let tabs: [GlassTab<ID>]
    @Binding var selection: ID
    var onReselect: (ID) -> Void = { _ in }
    @StateObject private var drop = GlassDrop()
    @State private var over: Int?                 // the tab below the finger
    private let inset: CGFloat = 5

    var body: some View {
        GeometryReader { g in
            let cell = (g.size.width - inset * 2) / CGFloat(max(1, tabs.count))
            TimelineView(.animation(minimumInterval: nil, paused: !drop.running)) { time in
                let _ = drop.step(time.date)
                bar(cell, GooShape(head: drop.head, tail: drop.tail, width: cell + 20 * drop.press, height: GlassBar.height - inset * 2 + 18 * drop.press))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { touch($0.location.x, cell) }.onEnded { release($0.location.x, cell) })
            .onAppear { drop.place(middle(index, cell)) }
            .onChange(of: selection) { _, _ in if over == nil { drop.move(to: middle(index, cell), held: false) } }
            .onChange(of: g.size.width) { _, _ in drop.place(middle(index, cell)) }
        }
        .accessibilityRepresentation {
            HStack { ForEach(tabs) { t in Button(t.title) { choose(t.id) }.accessibilityAddTraits(t.id == selection ? .isSelected : []) } }
        }
    }

    private var index: Int { tabs.firstIndex { $0.id == selection } ?? 0 }
    private func middle(_ i: Int, _ cell: CGFloat) -> CGFloat { inset + cell * (CGFloat(i) + 0.5) }
    private func nearest(_ x: CGFloat, _ cell: CGFloat) -> Int { min(tabs.count - 1, max(0, Int((x - inset) / max(1, cell)))) }

    private func touch(_ x: CGFloat, _ cell: CGFloat) {
        let i = nearest(x, cell)
        if over == nil { UIImpactFeedbackGenerator(style: .soft).impactOccurred() } else if over != i { UISelectionFeedbackGenerator().selectionChanged() }
        over = i
        drop.move(to: min(middle(tabs.count - 1, cell) + 6, max(middle(0, cell) - 6, x)), held: true)
    }
    private func release(_ x: CGFloat, _ cell: CGFloat) {
        let i = nearest(x, cell)
        over = nil
        drop.move(to: middle(i, cell), held: false)
        if tabs.indices.contains(i) { choose(tabs[i].id) }
    }
    private func choose(_ id: ID) { if id == selection { onReselect(id) } else { selection = id } }

    private func bar(_ cell: CGFloat, _ goo: GooShape) -> some View {
        let press = min(1, max(0, drop.press))
        return ZStack {
            Capsule().fill(.ultraThinMaterial).shadow(color: .black.opacity(0.38), radius: 20, y: 9)
            Capsule().fill(LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
            Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.06), .white.opacity(0.20)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
            row(cell, lit: false, press: 0).mask { Rectangle().padding(-40).overlay { goo.blendMode(.destinationOut) }.compositingGroup() }
            goo.fill(LinearGradient(colors: [.white.opacity(0.20 - 0.04 * press), .white.opacity(0.09 - 0.05 * press)], startPoint: .top, endPoint: .bottom))
            goo.stroke(SV.accent.opacity(0.65 * press), lineWidth: 7).blur(radius: 5).mask { goo }          // light that bends at the edge
            row(cell, lit: true, press: press).mask { goo }
            goo.stroke(LinearGradient(colors: [.white.opacity(0.22 + 0.6 * press), .white.opacity(0.04 + 0.1 * press), .white.opacity(0.10 + 0.4 * press)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.9)
        }
        .scaleEffect(1 + 0.012 * press)
    }

    private func row(_ cell: CGFloat, lit: Bool, press: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { i, t in
                let away = middle(i, cell) - drop.head, near = max(0, 1 - abs(away) / cell)
                VStack(spacing: 4) {
                    Image(systemName: t.icon).font(.system(size: 19, weight: .medium)).frame(height: 23)
                        .overlay(alignment: .topTrailing) { if t.badge { Circle().fill(SV.warn).frame(width: 8, height: 8).offset(x: 5, y: -1) } }
                    Text(t.title).font(.system(size: 10, weight: lit ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(lit ? Color(red: 1, green: 0.78, blue: 0.27) : Color.white.opacity(0.72))
                .scaleEffect(1 + 0.24 * press * near).offset(x: away * 0.06 * press)          // magnified, as through a lens
                .frame(width: cell)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)          // as large as the bar, so the drop has the same coordinates
    }
}
