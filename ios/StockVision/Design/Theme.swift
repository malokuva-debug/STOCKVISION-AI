import SwiftUI

/// StockVision design tokens. One place to change the look of the whole app.
/// Direction: premium, calm operations tool: navy surfaces, one blue accent, colour reserved for status.
enum SV {
    // STOCKVISION GO palette (approved mockup): deep navy surfaces, blue accent, silver text
    static let bg = Color(red: 0x0B / 255, green: 0x12 / 255, blue: 0x1E / 255)
    static let surface = Color(red: 0x13 / 255, green: 0x1D / 255, blue: 0x2C / 255)
    static let raised = Color(red: 0x1B / 255, green: 0x28 / 255, blue: 0x3B / 255)
    static let stroke = Color.white.opacity(0.08)
    static let accent = Color(red: 0x3B / 255, green: 0x86 / 255, blue: 0xFF / 255)
    static let onAccent = Color.white
    static let ok = Color(red: 0.24, green: 0.78, blue: 0.50)                                // confirmed sale, online
    static let warn = Color(red: 0.96, green: 0.70, blue: 0.22)                              // suspicious
    static let danger = Color(red: 0.95, green: 0.38, blue: 0.38)                            // action required
    static let textSecondary = Color(red: 0x93 / 255, green: 0xA1 / 255, blue: 0xB5 / 255)

    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .bold) }
    static func number(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .rounded).monospacedDigit() }
}

// MARK: - Logo

struct ViewfinderMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let l = min(rect.width, rect.height) * 0.30
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + l))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))
        p.move(to: CGPoint(x: rect.maxX - l, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))
        p.move(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))
        return p
    }
}

struct SVLogo: View {
    var size: CGFloat = 72
    var body: some View {
        ZStack {
            ViewfinderMark()
                .stroke(SV.accent, style: StrokeStyle(lineWidth: size * 0.07, lineCap: .round, lineJoin: .round))
            HStack(alignment: .bottom, spacing: size * 0.06) {
                ForEach([0.34, 0.50, 0.26], id: \.self) { h in
                    Capsule().fill(SV.accent.opacity(0.9)).frame(width: size * 0.09, height: size * h)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Surfaces

private struct SVCardModifier: ViewModifier {
    let padding: CGFloat
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SV.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SV.stroke, lineWidth: 1))
    }
}

extension View {
    func svCard(padding: CGFloat = 16) -> some View { modifier(SVCardModifier(padding: padding)) }
    /// Full-screen dark backdrop for plain views.
    func svBackdrop() -> some View { background(SV.bg.ignoresSafeArea()) }
    /// For List / Form screens.
    func svScreen() -> some View { scrollContentBackground(.hidden).background(SV.bg.ignoresSafeArea()) }
}

// MARK: - Buttons

private struct SVPrimaryBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    var body: some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(SV.onAccent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(SV.accent.opacity(isEnabled ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct SVSecondaryBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    var body: some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(SV.accent.opacity(isEnabled ? 1 : 0.4))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(SV.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SV.stroke, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SVPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { SVPrimaryBody(configuration: configuration) }
}

struct SVSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { SVSecondaryBody(configuration: configuration) }
}

// MARK: - Small components

struct SVStatTile: View {
    let title: String
    let value: String
    let icon: String
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.15), in: Circle())
            Text(value).font(SV.number(30)).foregroundStyle(.white)
            Text(title).font(.caption).foregroundStyle(SV.textSecondary)
        }
        .svCard()
    }
}

struct SVSectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(1.2)
            .foregroundStyle(SV.textSecondary)
    }
}
