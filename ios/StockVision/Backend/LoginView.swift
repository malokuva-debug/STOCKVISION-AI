import SwiftUI

struct LoginView: View {
    @ObservedObject var auth: AuthStore
    @ObservedObject var worker: WorkerSessionStore
    @EnvironmentObject private var language: LanguageStore
    let useOffline: () -> Void
    @State private var email = ""
    @State private var password = ""
    @State private var showLanguages = false
    @State private var showWorkerJoin = false
    @State private var showWorkerSignIn = false

    private var canSubmit: Bool { email.contains("@") && password.count >= 6 && !auth.isWorking }

    private var languageName: String {
        AppLanguage.all.first(where: { $0.code == language.effective })?.nativeName ?? language.effective
    }

    private func field<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(14)
            .background(SV.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SV.stroke, lineWidth: 1))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                HStack {
                    Spacer()
                    Button { showLanguages = true } label: {
                        Label(languageName, systemImage: "globe")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(SV.surface, in: Capsule())
                            .overlay(Capsule().stroke(SV.stroke, lineWidth: 1))
                    }
                    .tint(SV.accent)
                }

                VStack(spacing: 14) {
                    SVLogo(size: 84)
                    Text("STOCKVISION GO")
                        .font(SV.display(32)).tracking(1.5).foregroundStyle(.white)
                    Text(tr("Count stock for your bars and restaurants – shared live with your team."))
                        .font(.subheadline).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
                }
                .padding(.top, 8)

                if SupabaseConfig.isConfigured {
                    Button { Task { await auth.signInWithGoogle() } } label: {
                        Label(tr("Continue with Google"), systemImage: "globe")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(.black)
                    }
                    .disabled(auth.isWorking)

                    HStack(spacing: 12) {
                        Rectangle().fill(SV.stroke).frame(height: 1)
                        Text(tr("or")).font(.caption).foregroundStyle(SV.textSecondary)
                        Rectangle().fill(SV.stroke).frame(height: 1)
                    }

                    VStack(spacing: 12) {
                        field {
                            TextField(tr("Email"), text: $email)
                                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .textContentType(.emailAddress)
                        }
                        field {
                            SecureField(tr("Password (min. 6 characters)"), text: $password)
                                .textContentType(.password)
                        }
                        Button(tr("Sign in")) { Task { await auth.signIn(email: email, password: password) } }
                            .buttonStyle(SVPrimaryButtonStyle()).disabled(!canSubmit).padding(.top, 4)
                        Button(tr("Create account")) { Task { await auth.signUp(email: email, password: password) } }
                            .buttonStyle(SVSecondaryButtonStyle()).disabled(!canSubmit)
                        HStack(spacing: 22) {
                            if !WorkerVenues.all.isEmpty { Button(tr("Worker sign-in")) { showWorkerSignIn = true } }
                            Button(tr("I have a join code")) { showWorkerJoin = true }
                        }
                        .font(.footnote.weight(.semibold)).foregroundStyle(SV.accent).padding(.top, 6)
                    }

                    if auth.isWorking { ProgressView().tint(SV.accent) }
                    if let message = auth.errorMessage { Text(message).font(.footnote).foregroundStyle(SV.danger).multilineTextAlignment(.center) }
                    if let info = auth.infoMessage { Text(info).font(.footnote).foregroundStyle(SV.ok).multilineTextAlignment(.center) }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(tr("Online sign-in is not set up in this build"), systemImage: "exclamationmark.triangle").font(.headline).foregroundStyle(SV.warn)
                        Text(tr("Add the SUPABASE_URL and SUPABASE_ANON_KEY secrets to the GitHub repository and rebuild. You can still use the app on this device only."))
                            .font(.footnote).foregroundStyle(SV.textSecondary)
                    }
                    .svCard()
                }

                Button(tr("Continue without an account (this device only)"), action: useOffline)
                    .font(.footnote).foregroundStyle(SV.textSecondary).padding(.top, 4)
            }
            .padding(24)
        }
        .scrollDismissesKeyboard(.interactively)
        .svBackdrop()
        .sheet(isPresented: $showWorkerJoin) { WorkerJoinView(store: worker) }
        .sheet(isPresented: $showWorkerSignIn) { WorkerPINLoginView(store: worker) }
        .sheet(isPresented: $showLanguages) {
            NavigationStack {
                LanguagePickerView(store: language, isFirstLaunch: false, onDone: { showLanguages = false })
                    .navigationBarTitleDisplayMode(.inline)
            }
            .preferredColorScheme(.dark)
        }
    }
}
