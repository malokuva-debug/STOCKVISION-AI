import SwiftUI

struct LoginView: View {
    @ObservedObject var auth: AuthStore
    @ObservedObject var worker: WorkerSessionStore
    @EnvironmentObject private var language: LanguageStore
    @State private var email = ""
    @State private var password = ""
    @State private var sheet: Sheet?
    @State private var pinError: String?
    @State private var checkingPIN = false
    @State private var choices: [WorkerAccess.Venue] = []
    private enum Sheet: String, Identifiable { case languages, forgot, code; var id: String { rawValue } }

    private var canSubmit: Bool { email.contains("@") && !password.isEmpty && !auth.isWorking && !checkingPIN }
    private var languageName: String { AppLanguage.all.first { $0.code == language.effective }?.nativeName ?? language.effective }

    /// One form for everyone: a business owner has a password, an employee a PIN of 4 to 8 digits.
    private func signIn() async {
        pinError = nil
        var refused: Error?
        if WorkerAccess.isPIN(password) {
            do { try await tryPIN(nil); return }
            catch BackendError.http(let code, let text) where [400, 401, 429].contains(code) { refused = BackendError.http(code, text) }       // an owner's password may also be only digits
            catch { pinError = WorkerAccess.message(error); return }
        }
        await auth.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password)
        if auth.session == nil, let refused { pinError = WorkerAccess.message(refused) }
    }
    private func pinSignIn(_ venue: String) async { do { try await tryPIN(venue) } catch { pinError = WorkerAccess.message(error) } }
    private func tryPIN(_ venue: String?) async throws {
        checkingPIN = true
        defer { checkingPIN = false }
        choices = try await worker.signIn(email: email, pin: password, venueId: venue)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                HStack {
                    Spacer()
                    Button { sheet = .languages } label: { Label(languageName, systemImage: "globe").font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7).background(SV.surface, in: Capsule()).overlay(Capsule().stroke(SV.stroke, lineWidth: 1)) }.tint(SV.accent)
                }
                VStack(spacing: 14) {
                    SVLogo(size: 118)
                    SVWordmark(size: 36)
                    Text(tr("Your venues, cameras and sales in one place.")).font(.subheadline).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
                }.padding(.top, 8)
                if SupabaseConfig.isConfigured {
                    VStack(spacing: 12) {
                        TextField(tr("Email"), text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username).loginField()
                        SecureField(tr("Password or PIN"), text: $password).textContentType(.password).submitLabel(.go).onSubmit { if canSubmit { Task { await signIn() } } }.loginField()
                        Button { Task { await signIn() } } label: { if auth.isWorking || checkingPIN { ProgressView().tint(SV.onAccent) } else { Text(tr("Sign in")) } }
                            .buttonStyle(SVPrimaryButtonStyle()).disabled(!canSubmit).padding(.top, 4)
                        if let message = pinError ?? auth.errorMessage { Text(message).font(.footnote).foregroundStyle(SV.danger).multilineTextAlignment(.center) }
                        HStack { Button(tr("Forgot password?")) { sheet = .forgot }; Spacer(); Button(tr("I have a code")) { sheet = .code } }.font(.footnote.weight(.semibold)).tint(SV.accent).padding(.top, 4)
                    }
                } else { Label(tr("Online sign-in is not set up in this build"), systemImage: "exclamationmark.triangle").font(.headline).foregroundStyle(SV.warn).svCard() }
            }.padding(24).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(alignment: .top) { RadialGradient(colors: [SV.accent.opacity(0.20), .clear], center: .top, startRadius: 0, endRadius: 420).frame(height: 520).ignoresSafeArea() }
        .svBackdrop()
        // only after the right PIN, and only the venues of this person
        .confirmationDialog(tr("Where do you work today?"), isPresented: Binding(get: { !choices.isEmpty }, set: { if !$0 { choices = [] } }), titleVisibility: .visible) {
            ForEach(choices) { v in Button(v.name) { Task { await pinSignIn(v.id) } } }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .languages: NavigationStack { LanguagePickerView(store: language, isFirstLaunch: false, onDone: { sheet = nil }).navigationBarTitleDisplayMode(.inline) }.modalRoot()
            case .forgot: EmailCodeView(auth: auth, worker: worker, email: email, forgot: true)
            case .code: EmailCodeView(auth: auth, worker: worker, email: email, forgot: false)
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
    @ObservedObject var worker: WorkerSessionStore
    @State var email: String
    let forgot: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var sent = false
    @State private var busy = false
    @State private var error: String?
    @State private var invite: WorkerInvite?

    var body: some View {
        NavigationStack {
            SVForm {
                Section { TextField(tr("Email"), text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(sent) }
                    footer: { if !forgot { Text(tr("Enter the email you were invited with and the code you were given.")) } else if !sent { Text(tr("You get an email to choose a new password.") + "\n" + tr("Employees: ask the owner for a new code.")) } }
                if !forgot { Section { TextField(tr("Code"), text: $code).keyboardType(.asciiCapable).textInputAutocapitalization(.characters).autocorrectionDisabled().textContentType(.oneTimeCode).font(.title3.monospaced()) } }
                if sent { Label(tr("If this email has an account, a message is on its way. Open it on this iPhone."), systemImage: "envelope.badge.fill").font(.subheadline).foregroundStyle(.white) }
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
                Button { if sent { dismiss() } else { Task { await go() } } } label: { HStack { Spacer(); if busy { ProgressView() }; Text(sent ? tr("OK") : (forgot ? tr("Send email") : tr("Continue"))).fontWeight(.semibold); Spacer() } }.disabled(busy || !email.contains("@") || (!forgot && typed.count < 6))
            }
            .navigationTitle(forgot ? tr("Forgot password?") : tr("I have a code")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } } }
            .navigationDestination(item: $invite) { WorkerJoinView(store: worker, invite: $0) }
        }.modalRoot()
    }
    private var typed: String { code.uppercased().filter { $0.isLetter || $0.isNumber } }
    /// Email and code decide where it goes: digits are for a new business owner, letters and digits for an employee.
    private func go() async {
        busy = true; error = nil
        defer { busy = false }
        let address = email.trimmingCharacters(in: .whitespaces).lowercased()
        if forgot {
            do { try await auth.sendPasswordEmail(address); sent = true } catch BackendError.http { error = tr("The email could not be sent. Contact Gastro Smart.") } catch { self.error = goMessage(error) }
            return
        }
        if typed.contains(where: \.isLetter) {
            do { invite = WorkerInvite(email: address, code: typed, venues: try await WorkerAccess.redeem(email: address, code: typed)) }
            catch BackendError.http(401, _) { error = tr("This code does not fit this email, or it is no longer valid.") }
            catch { self.error = WorkerAccess.message(error) }
            return
        }
        do {
            do { try await auth.accept(kind: "invite", email: address, code: code.filter(\.isNumber)) }
            catch BackendError.http(let status, _) where status < 500 && status != 429 { try await auth.accept(kind: "recovery", email: address, code: code.filter(\.isNumber)) }     // the same field takes both kinds
        } catch BackendError.http(429, _) { error = tr("Too many wrong attempts. Try again later.") }
        catch BackendError.http(let status, _) where status < 500 { error = tr("This code does not fit this email, or it is no longer valid.") }
        catch { self.error = goMessage(error) }
    }
}
