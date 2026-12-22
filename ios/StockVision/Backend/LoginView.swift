import SwiftUI

struct LoginView: View {
    @ObservedObject var auth: AuthStore
    @ObservedObject var worker: WorkerSessionStore
    @EnvironmentObject private var language: LanguageStore
    @State private var email = ""
    @State private var password = ""
    @State private var sheet: Sheet?
    private enum Sheet: String, Identifiable { case languages, forgot, code, join, employee; var id: String { rawValue } }

    private var canSubmit: Bool { email.contains("@") && !password.isEmpty && !auth.isWorking }
    private var languageName: String { AppLanguage.all.first { $0.code == language.effective }?.nativeName ?? language.effective }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                HStack {
                    Spacer()
                    Button { sheet = .languages } label: { Label(languageName, systemImage: "globe").font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7).background(SV.surface, in: Capsule()).overlay(Capsule().stroke(SV.stroke, lineWidth: 1)) }.tint(SV.accent)
                }
                VStack(spacing: 14) {
                    SVLogo(size: 118)
                    SVWordmark(size: 36, centered: true)
                    Text(tr("Your venues, cameras and sales in one place.")).font(.subheadline).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
                }.padding(.top, 8)
                if SupabaseConfig.isConfigured {
                    VStack(spacing: 12) {
                        TextField(tr("Email"), text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username).loginField()
                        SecureField(tr("Password"), text: $password).textContentType(.password).loginField()
                        Button { Task { await auth.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password) } } label: { if auth.isWorking { ProgressView().tint(SV.onAccent) } else { Text(tr("Sign in")) } }
                            .buttonStyle(SVPrimaryButtonStyle()).disabled(!canSubmit).padding(.top, 4)
                        if let message = auth.errorMessage { Text(message).font(.footnote).foregroundStyle(SV.danger).multilineTextAlignment(.center) }
                        HStack { Button(tr("Forgot password?")) { sheet = .forgot }; Spacer(); Button(tr("I have a code")) { sheet = .code } }.font(.footnote.weight(.semibold)).tint(SV.accent).padding(.top, 4)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text(tr("Employees")).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        HStack(spacing: 10) {
                            if !WorkerVenues.all.isEmpty { Button(tr("Employee sign-in")) { sheet = .employee }.buttonStyle(SVSecondaryButtonStyle()) }
                            Button(tr("I have a join code")) { sheet = .join }.buttonStyle(SVSecondaryButtonStyle())
                        }
                    }.svCard()
                } else { Label(tr("Online sign-in is not set up in this build"), systemImage: "exclamationmark.triangle").font(.headline).foregroundStyle(SV.warn).svCard() }
            }.padding(24).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(alignment: .top) { RadialGradient(colors: [SV.accent.opacity(0.20), .clear], center: .top, startRadius: 0, endRadius: 420).frame(height: 520).ignoresSafeArea() }
        .svBackdrop()
        .sheet(item: $sheet) { s in
            switch s {
            case .languages: NavigationStack { LanguagePickerView(store: language, isFirstLaunch: false, onDone: { sheet = nil }).navigationBarTitleDisplayMode(.inline) }.modalRoot()
            case .forgot: EmailCodeView(auth: auth, email: email, forgot: true)
            case .code: EmailCodeView(auth: auth, email: email, forgot: false)
            case .join: WorkerJoinView(store: worker)
            case .employee: WorkerPINLoginView(store: worker)
            }
        }
    }
}

private extension View {
    func loginField() -> some View { padding(15).background(SV.raised, in: RoundedRectangle(cornerRadius: 13, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(SV.stroke, lineWidth: 1)) }
}

/// Asks for a password email, or takes the code that was passed on with an invitation.
private struct EmailCodeView: View {
    @ObservedObject var auth: AuthStore
    @State var email: String
    let forgot: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var sent = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            SVForm {
                Section { TextField(tr("Email"), text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(sent) }
                    footer: { if forgot && !sent { Text(tr("You get an email to choose a new password.")) } }
                if !forgot { Section { TextField(tr("Code"), text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode).font(.title3.monospacedDigit()) } }
                if sent { Label(tr("If this email has an account, a message is on its way. Open it on this iPhone."), systemImage: "envelope.badge.fill").font(.subheadline).foregroundStyle(.white) }
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
                Button { if sent { dismiss() } else { Task { await go() } } } label: { HStack { Spacer(); if busy { ProgressView() }; Text(sent ? tr("OK") : (forgot ? tr("Send email") : tr("Continue"))).fontWeight(.semibold); Spacer() } }.disabled(busy || !email.contains("@") || (!forgot && code.filter(\.isNumber).count < 6))
            }
            .navigationTitle(forgot ? tr("Forgot password?") : tr("I have a code")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } } }
        }.modalRoot()
    }
    private func go() async {
        busy = true; error = nil
        defer { busy = false }
        let address = email.trimmingCharacters(in: .whitespaces).lowercased()
        if forgot {
            do { try await auth.sendPasswordEmail(address); sent = true } catch BackendError.http { error = tr("The email could not be sent. Contact Gastro Smart.") } catch { self.error = goMessage(error) }
            return
        }
        do {
            do { try await auth.accept(kind: "invite", email: address, code: code.filter(\.isNumber)) }
            catch BackendError.http(let status, _) where status < 500 && status != 429 { try await auth.accept(kind: "recovery", email: address, code: code.filter(\.isNumber)) }     // the same field takes both kinds
        } catch BackendError.http(429, _) { error = tr("Too many wrong attempts. Try again later.") }
        catch BackendError.http(let status, _) where status < 500 { error = tr("This code is wrong or no longer valid.") }
        catch { self.error = goMessage(error) }
    }
}
