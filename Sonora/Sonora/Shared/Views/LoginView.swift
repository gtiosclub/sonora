import SwiftUI

/// Log in / sign up. Same look as onboarding and the profile screens: cream page,
/// Tuxley, plum headings, labelled white fields with a lavender outline, green button.
struct LoginView: View {
    @Environment(AuthManager.self) private var auth

    @State private var username = ""
    @State private var email = ""
    @State private var password = ""
    @State private var isSigningUp = false
    @State private var errorMessage: String?
    @State private var isWorking = false
    @FocusState private var focused: Field?

    private enum Field { case username, email, password }

    private var canSubmit: Bool {
        !email.isEmpty && !password.isEmpty && (!isSigningUp || !username.isEmpty) && !isWorking
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                TuxelyWaveView()
                    .frame(width: 180, height: 180)
                    .padding(.top, 32)

                VStack(spacing: 6) {
                    Text(isSigningUp ? "Join Sonora" : "Welcome back")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(ProfilePalette.deepPlum)
                        .multilineTextAlignment(.center)
                    Text(isSigningUp
                         ? "Create an account to start practicing."
                         : "Log in to keep practicing the conversations that matter.")
                        .font(.subheadline)
                        .foregroundStyle(ProfilePalette.secondaryText)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: 16) {
                    if isSigningUp {
                        field("USERNAME") {
                            HStack(spacing: 2) {
                                Text("@").foregroundStyle(ProfilePalette.secondaryText)
                                TextField("username", text: $username)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .textContentType(.nickname)
                                    .focused($focused, equals: .username)
                                    .submitLabel(.next)
                                    .onSubmit { focused = .email }
                            }
                        }
                    }

                    field("EMAIL") {
                        // verbatim, so the placeholder isn't turned into a blue mailto link
                        TextField("Email", text: $email, prompt: Text(verbatim: "you@example.com"))
                            .textInputAutocapitalization(.never)
                            .keyboardType(.emailAddress)
                            .autocorrectionDisabled()
                            .textContentType(.username)
                            .focused($focused, equals: .email)
                            .submitLabel(.next)
                            .onSubmit { focused = .password }
                    }

                    field("PASSWORD") {
                        SecureField("Password", text: $password)
                            .textContentType(isSigningUp ? .oneTimeCode : .password)
                            .id(isSigningUp) // rebuild the field so iOS re-reads the content type when toggling
                            .focused($focused, equals: .password)
                            .submitLabel(.go)
                            .onSubmit { if canSubmit { Task { await submit() } } }
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Button {
                    focused = nil
                    Task { await submit() }
                } label: {
                    Group {
                        if isWorking {
                            ProgressView().tint(.white)
                        } else {
                            Text(isSigningUp ? "Create account" : "Log in").font(.headline)
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(RoundedRectangle(cornerRadius: 14).fill(ProfilePalette.calmGreen))
                }
                .disabled(!canSubmit)
                .opacity(canSubmit ? 1 : 0.5)
                .padding(.top, 4)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isSigningUp.toggle() }
                    errorMessage = nil
                } label: {
                    Text(isSigningUp ? "Have an account? " : "New here? ")
                        .foregroundStyle(ProfilePalette.secondaryText)
                    + Text(isSigningUp ? "Log in" : "Sign up")
                        .foregroundStyle(ProfilePalette.deepPlum)
                        .fontWeight(.bold)
                }
                .font(.subheadline)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .fontDesign(.rounded)
        .foregroundStyle(ProfilePalette.primaryText)
        .background(ProfilePalette.softBeige.ignoresSafeArea())
        .preferredColorScheme(.light)
    }

    // MARK: - Pieces

    /// Same labelled field as onboarding.
    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ProfilePalette.secondaryText)

            content()
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14).fill(.white))
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(ProfilePalette.lavender, lineWidth: 1.5))
        }
    }

    private func submit() async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
            if isSigningUp {
                try await auth.signUp(username: username, email: trimmedEmail, password: password)
            } else {
                try await auth.signIn(email: trimmedEmail, password: password)
            }
            // No navigation code: AuthManager's listener updates state and RootView reacts.
        } catch {
            errorMessage = AuthManager.friendlyMessage(for: error)
        }
    }
}

#Preview {
    LoginView()
        .environment(AuthManager())
}
