import SwiftUI

/// Full-screen language selector. Shown before the login form on first launch
/// and reachable again from Settings. The caller provides the NavigationStack (needed for search).
struct LanguagePickerView: View {
    @ObservedObject var store: LanguageStore
    var isFirstLaunch: Bool = true
    var onDone: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selected: String

    init(store: LanguageStore, isFirstLaunch: Bool = true, onDone: (() -> Void)? = nil) {
        self.store = store
        self.isFirstLaunch = isFirstLaunch
        self.onDone = onDone
        let suggestedCode = AppLanguage.suggested().first?.code ?? "en"
        _selected = State(initialValue: store.code ?? suggestedCode)
    }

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
        Button { selected = language.code } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.nativeName).font(.body.weight(.medium)).foregroundStyle(.white)
                    Text(language.englishName).font(.caption).foregroundStyle(SV.textSecondary)
                }
                Spacer()
                if selected == language.code {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(SV.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(selected == language.code ? SV.accent.opacity(0.12) : SV.surface)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let chosen = AppLanguage.all.first(where: { $0.code == selected }), !chosen.hasTranslation {
                Text(tr("Some screens may still appear in English while translations are added."))
                    .font(.caption).foregroundStyle(SV.warn).multilineTextAlignment(.center)
            }
            Button(tr("Continue")) {
                store.choose(selected)
                if let onDone { onDone() } else if !isFirstLaunch { dismiss() }
            }
            .buttonStyle(SVPrimaryButtonStyle())
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(SV.bg)
    }
}
