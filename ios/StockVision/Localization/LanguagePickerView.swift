import SwiftUI

/// Albanian or English. Shown before the login form on first launch and reachable again from Settings.
struct LanguagePickerView: View {
    @ObservedObject var store: LanguageStore
    var isFirstLaunch: Bool = true
    var onDone: (() -> Void)? = nil

    init(store: LanguageStore, isFirstLaunch: Bool = true, onDone: (() -> Void)? = nil) {
        self.store = store
        self.isFirstLaunch = isFirstLaunch
        self.onDone = onDone
    }

    var body: some View {
        VStack(spacing: 14) {
            if isFirstLaunch { Spacer(); SVLogo(size: 54) }
            Text(tr("Choose your language")).font(SV.display(28)).foregroundStyle(.white).multilineTextAlignment(.center).padding(.vertical, 12)
            ForEach(AppLanguage.all) { row($0) }
            Spacer()
            if isFirstLaunch {
                Button(tr("Continue")) { store.select(store.effective); store.finishOnboarding(); onDone?() }.buttonStyle(SVPrimaryButtonStyle())
            }
        }
        .padding(20)
        .svBackdrop()
    }

    private func row(_ language: AppLanguage) -> some View {
        let on = store.effective == language.code
        return Button { store.select(language.code) } label: {
            HStack {
                Text(language.nativeName).font(.title3.weight(.medium)).foregroundStyle(.white)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? SV.accent : SV.textSecondary)
            }
            .padding(18)
            .background(on ? SV.accent.opacity(0.14) : SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(on ? SV.accent : SV.stroke, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
