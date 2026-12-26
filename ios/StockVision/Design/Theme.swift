import SwiftUI

/// StockVision design tokens. One place to change the look of the whole app.
/// Direction: premium, calm operations tool: dark grey surfaces, one gold accent, colour reserved for status.
enum SV {
    // Gastro Smart style sheet: near-black grey surfaces, rich gold, green for money. Colour otherwise only for status.
    static let bg = Color(red: 0x0A / 255, green: 0x0B / 255, blue: 0x0F / 255)
    static let surface = Color(red: 0x1A / 255, green: 0x1B / 255, blue: 0x21 / 255)
    static let raised = Color(red: 0x26 / 255, green: 0x28 / 255, blue: 0x2F / 255)
    static let stroke = Color.white.opacity(0.06)
    static let accent = Color(red: 0xF5 / 255, green: 0xB8 / 255, blue: 0x2E / 255)
    static let onAccent = Color(red: 0x17 / 255, green: 0x12 / 255, blue: 0x0A / 255)       // dark text on gold
    static let ok = Color(red: 0x12 / 255, green: 0xAD / 255, blue: 0x55 / 255)             // confirmed sale, online
    static let warn = Color(red: 0xFF / 255, green: 0x8F / 255, blue: 0x3F / 255)           // suspicious; clearly not the gold
    static let danger = Color(red: 0xF2 / 255, green: 0x54 / 255, blue: 0x4D / 255)         // action required
    static let textSecondary = Color(red: 0xA2 / 255, green: 0xA4 / 255, blue: 0xAC / 255)
    static let gold = LinearGradient(colors: [Color(red: 0xF9 / 255, green: 0xC5 / 255, blue: 0x44 / 255), Color(red: 0xEF / 255, green: 0xAE / 255, blue: 0x20 / 255)], startPoint: .top, endPoint: .bottom)
    static let money = LinearGradient(colors: [Color(red: 0xFF / 255, green: 0xD2 / 255, blue: 0x5E / 255), Color(red: 0xF5 / 255, green: 0xB8 / 255, blue: 0x2E / 255), Color(red: 0xD9 / 255, green: 0x8F / 255, blue: 0x12 / 255)], startPoint: .topLeading, endPoint: .bottomTrailing)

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
        Image("Logo").resizable().interpolation(.high).scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// The name in its two colours.
struct SVWordmark: View {
    var size: CGFloat = 17
    var body: some View {
        (Text("Gastro").foregroundColor(.white) + Text(" Smart").foregroundColor(SV.accent)).font(.system(size: size, weight: .bold)).lineLimit(1).fixedSize().accessibilityLabel("Gastro Smart")
    }
}

// MARK: - Surfaces

private struct SVCardModifier: ViewModifier {
    let padding: CGFloat
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

extension View {
    func svCard(padding: CGFloat = 16) -> some View { modifier(SVCardModifier(padding: padding)) }
    /// Full-screen dark backdrop for plain views.
    func svBackdrop() -> some View { modifier(TabBarRoom()).background(SV.bg.ignoresSafeArea()) }
    /// For List / Form screens.
    func svScreen() -> some View { scrollContentBackground(.hidden).modifier(TabBarRoom()).background(SV.bg.ignoresSafeArea()) }
}

/// The bar at the top of every page: a white arrow without words, the title in the middle, the colour of the page.
@MainActor enum SVBar {
    static func style() {
        let a = UINavigationBarAppearance(); a.configureWithOpaqueBackground(); a.backgroundColor = UIColor(SV.bg); a.shadowColor = .clear
        a.titleTextAttributes = [.foregroundColor: UIColor.white, .font: UIFont.systemFont(ofSize: 19, weight: .semibold)]
        a.backButtonAppearance.normal.titleTextAttributes = [.foregroundColor: UIColor.clear]; a.backButtonAppearance.highlighted.titleTextAttributes = [.foregroundColor: UIColor.clear]
        let bar = UINavigationBar.appearance(); bar.standardAppearance = a; bar.compactAppearance = a; bar.scrollEdgeAppearance = a; bar.tintColor = .white
    }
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
            .background(SV.gold.opacity(isEnabled ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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

/// "Add", in the corner of a page.
struct RoundPlus: View { var body: some View { Image(systemName: "plus").font(.system(size: 17, weight: .bold)).foregroundStyle(SV.onAccent).frame(width: 40, height: 40).background(SV.gold, in: Circle()) } }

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
