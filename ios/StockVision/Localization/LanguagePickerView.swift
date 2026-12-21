import SwiftUI

/// Full-screen language selector. Shown before the login form on first launch
/// and reachable again from Settings. The caller provides the NavigationStack (needed for search).
struct LanguagePickerView: View {
    @ObservedObject var store: LanguageStore
    var isFirstLaunch: Bool = true
    var onDone: (() -> Void)? = nil

    @State private var search = ""

    init(store: LanguageStore, isFirstLaunch: Bool = true, onDone: (() -> Void)? = nil) {
        self.store = store
        self.isFirstLaunch = isFirstLaunch
        self.onDone = onDone
    }

    /// The language currently applied (or, before any choice, the device's first preferred language).
    private var current: String { store.code ?? AppLanguage.suggested().first?.code ?? "en" }

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    private var filtered: [AppLanguage] {
        guard !query.isEmpty else { return AppLanguage.all }
        return AppLanguage.all.filter {
            $0.nativeName.localizedCaseInsensitiveContains(query)
            || $0.englishName.localizedCaseInsensitiveContains(query)
            || $0.code.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            List {
                if query.isEmpty {
                    Section {
                        ForEach(AppLanguage.suggested()) { row($0) }
                    } header: { SVSectionLabel(text: tr("Suggested")) }
                }
                Section {
                    ForEach(filtered) { row($0) }
                } header: { SVSectionLabel(text: tr("All languages")) }
            }
            .listStyle(.insetGrouped)
            .svScreen()
            footer
        }
        .svBackdrop()
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: tr("Search languages"))
    }

    private var header: some View {
        VStack(spacing: 10) {
            if isFirstLaunch { SVLogo(size: 54).padding(.top, 28) }
            Text(tr("Choose your language")).font(SV.display(28)).foregroundStyle(.white)
                .padding(.top, isFirstLaunch ? 0 : 20)
        }
        .padding(.bottom, 8)
    }

    private func row(_ language: AppLanguage) -> some View {
        Button { store.select(language.code) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.nativeName).font(.body.weight(.medium)).foregroundStyle(.white)
                    Text(language.englishName).font(.caption).foregroundStyle(SV.textSecondary)
                }
                Spacer()
                if current == language.code {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(SV.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(current == language.code ? SV.accent.opacity(0.12) : SV.surface)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let chosen = AppLanguage.all.first(where: { $0.code == current }), !chosen.hasTranslation {
                Text(tr("Some screens may still appear in English while translations are added."))
                    .font(.caption).foregroundStyle(SV.warn).multilineTextAlignment(.center)
            }
            if isFirstLaunch {
                Button(tr("Continue")) {
                    store.select(current)
                    store.finishOnboarding()
                    onDone?()
                }
                .buttonStyle(SVPrimaryButtonStyle())
            }
        }
        .padding(.horizontal, 20).padding(.vertical, isFirstLaunch ? 12 : 4)
        .background(SV.bg)
    }
}
