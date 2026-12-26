import SwiftUI

// The bar at the bottom of all three apps: as wide as the screen, filled symbols, the open tab in gold.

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

struct BarTab<ID: Hashable>: Identifiable { let id: ID; let title: String; let icon: String; var badge = false }

private let barHeight: CGFloat = 58

extension View {
    func bottomBar<ID: Hashable>(_ tabs: [BarTab<ID>], selection: Binding<ID>, onReselect: @escaping (ID) -> Void = { _ in }) -> some View {
        ZStack(alignment: .bottom) {
            environment(\.tabBarSpace, barHeight)
            BottomBar(tabs: tabs, selection: selection, onReselect: onReselect).ignoresSafeArea(.keyboard, edges: .bottom)
        }
    }
}

private struct BottomBar<ID: Hashable>: View {
    let tabs: [BarTab<ID>]
    @Binding var selection: ID
    let onReselect: (ID) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { t in
                Button { UISelectionFeedbackGenerator().selectionChanged(); if t.id == selection { onReselect(t.id) } else { selection = t.id } } label: {
                    VStack(spacing: 5) {
                        Image(systemName: t.icon).font(.system(size: 20, weight: .medium)).frame(height: 24)
                            .overlay(alignment: .topTrailing) { if t.badge { Circle().fill(SV.warn).frame(width: 8, height: 8).offset(x: 6, y: -1) } }
                        Text(t.title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(t.id == selection ? SV.accent : Color.white.opacity(0.55)).frame(maxWidth: .infinity).frame(height: barHeight).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(t.title).accessibilityAddTraits(t.id == selection ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .background(alignment: .top) { SV.bg.ignoresSafeArea(edges: .bottom); Rectangle().fill(SV.stroke).frame(height: 1) }
    }
}
