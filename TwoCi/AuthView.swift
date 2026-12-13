import SwiftUI

/// Sign-in: enter your email, then type the 6-digit code from the email or
/// tap its link on this iPhone. The code is what makes sign-in work when the
/// link was opened on a computer first.
struct AuthView: View {
    @EnvironmentObject private var authManager: AuthManager
    @State private var email = ""
    @State private var password = ""

    /// Only Apple's review account signs in with a password.
    private var isReviewAccount: Bool {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == SupabaseConfig.reviewEmail
    }

    var body: some View {
        ZStack {
            AppTheme.navy
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 34) {
                    Spacer(minLength: 32)

                    Image("SplashWordmark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 150, height: 64)
                        .accessibilityLabel("2CI")

                    Group {
                        if let codeEmail = authManager.codeEmail {
                            CodeStep(email: codeEmail)
                                .transition(.asymmetric(
                                    insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .trailing).combined(with: .opacity)
                                ))
                        } else {
                            emailStep
                                .transition(.asymmetric(
                                    insertion: .move(edge: .leading).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)
                                ))
                        }
                    }
                    .frame(maxWidth: 430)

                    Spacer(minLength: 48)
                }
                .padding(.horizontal, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: authManager.codeEmail)
        .preferredColorScheme(.dark)
    }

    // MARK: - Email

    private var emailStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Welcome to 2CI")
                    .font(.display(.title, .bold))
                    .foregroundStyle(.white)

                Text("Sign in with the email your invite went to. We'll send you a code.")
                    .font(.reading(.subheadline))
                    .foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Email")
                    .font(.display(.caption, .semibold))
                    .foregroundStyle(.white.opacity(0.74))

                TextField("", text: $email, prompt: Text(verbatim: "you@company.com").foregroundStyle(AppTheme.navy.opacity(0.4)))
                    .accessibilityLabel("Email")
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit(submitEmail)
                    .padding(14)
                    .background(Color.white)
                    .foregroundStyle(AppTheme.navy)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if isReviewAccount {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Password")
                        .font(.display(.caption, .semibold))
                        .foregroundStyle(.white.opacity(0.74))

                    SecureField("", text: $password, prompt: Text("From the review notes").foregroundStyle(AppTheme.navy.opacity(0.4)))
                        .accessibilityLabel("Password")
                        .textContentType(.password)
                        .padding(14)
                        .background(Color.white)
                        .foregroundStyle(AppTheme.navy)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .transition(.opacity)
            }

            Button(action: submitEmail) {
                HStack {
                    if authManager.isWorking {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: isReviewAccount ? "arrow.right.circle.fill" : "envelope.fill")
                    }

                    Text(buttonTitle)
                }
                .font(.display(.headline, .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(AppTheme.oxblood)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .disabled(authManager.isWorking)

            if let errorMessage = authManager.errorMessage {
                MessageBanner(text: errorMessage, systemImage: "exclamationmark.triangle.fill", tint: AuthPalette.warning)
            }

            if !isReviewAccount {
                Button {
                    authManager.enterExistingCode(for: email)
                } label: {
                    Text("Already have a code?")
                        .font(.display(.subheadline, .semibold))
                        .foregroundStyle(AppTheme.powderBlue)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .disabled(authManager.isWorking)
            }

            #if DEBUG
            Button {
                authManager.continueInDemoMode()
            } label: {
                Label("Continue in demo", systemImage: "iphone")
                    .font(.display(.subheadline, .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            #endif
        }
        .animation(.easeInOut(duration: 0.2), value: isReviewAccount)
    }

    private func submitEmail() {
        Task {
            if isReviewAccount {
                await authManager.signInForReview(email: email, password: password)
            } else {
                await authManager.sendSignInEmail(to: email)
            }
        }
    }

    private var buttonTitle: String {
        switch (isReviewAccount, authManager.isWorking) {
        case (true, true): "Signing in"
        case (true, false): "Sign in"
        case (false, true): "Sending"
        case (false, false): "Email me a code"
        }
    }
}

// MARK: - Code

private struct CodeStep: View {
    @EnvironmentObject private var authManager: AuthManager
    let email: String

    @State private var code = ""
    @State private var shake = 0
    @FocusState private var isCodeFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Check your email")
                    .font(.display(.title, .bold))
                    .foregroundStyle(.white)

                Text("We sent a code to \(Text(verbatim: email).foregroundStyle(.white)). Type it here, or tap the link in the same email on this iPhone.")
                    .font(.reading(.subheadline))
                    .foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }

            CodeField(code: $code, isFocused: $isCodeFocused, isWorking: authManager.isWorking)
                .modifier(Shake(animatableData: CGFloat(shake)))
                .onChange(of: code) { _, newValue in
                    let digits = String(newValue.filter(\.isNumber).prefix(AuthManager.codeLength))
                    if digits != newValue {
                        code = digits
                        return
                    }
                    if digits.count == AuthManager.codeLength {
                        Task { await submit(digits) }
                    }
                }

            if let errorMessage = authManager.errorMessage {
                MessageBanner(text: errorMessage, systemImage: "exclamationmark.triangle.fill", tint: AuthPalette.warning)
                    .transition(.opacity)
            } else if let statusMessage = authManager.statusMessage {
                MessageBanner(text: statusMessage, systemImage: "checkmark.circle.fill", tint: AppTheme.powderBlue)
                    .transition(.opacity)
            }

            HStack(alignment: .firstTextBaseline) {
                ResendButton()
                Spacer(minLength: 12)
                Button("Use a different email") {
                    authManager.useDifferentEmail()
                }
                .font(.display(.subheadline, .semibold))
                .foregroundStyle(.white.opacity(0.72))
            }
            .disabled(authManager.isWorking)

            Text("Opened the email on a computer? The code works here all the same.")
                .font(.reading(.footnote))
                .foregroundStyle(.white.opacity(0.56))
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(.easeInOut(duration: 0.2), value: authManager.errorMessage)
        .onAppear { isCodeFocused = true }
    }

    private func submit(_ digits: String) async {
        await authManager.verifyCode(digits)
        if authManager.errorMessage != nil {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            withAnimation(.linear(duration: 0.4)) { shake += 1 }
            code = ""
            isCodeFocused = true
        }
    }
}

/// Six boxes over one hidden text field, so paste, the keyboard's code
/// suggestion from Mail, and backspace all behave like a normal field.
private struct CodeField: View {
    @Binding var code: String
    var isFocused: FocusState<Bool>.Binding
    let isWorking: Bool

    var body: some View {
        ZStack {
            TextField("", text: $code)
                .textContentType(.oneTimeCode)
                .keyboardType(.numberPad)
                .focused(isFocused)
                .foregroundStyle(.clear)
                .tint(.clear)
                .accessibilityLabel("\(AuthManager.codeLength)-digit code")
                .disabled(isWorking)

            HStack(spacing: 8) {
                ForEach(0..<AuthManager.codeLength, id: \.self) { index in
                    box(at: index)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture { isFocused.wrappedValue = true }
        .opacity(isWorking ? 0.6 : 1)
        .overlay {
            if isWorking {
                ProgressView().tint(AppTheme.navy)
            }
        }
    }

    private func box(at index: Int) -> some View {
        let characters = Array(code)
        let digit = index < characters.count ? String(characters[index]) : ""
        let isCurrent = isFocused.wrappedValue && index == min(characters.count, AuthManager.codeLength - 1)

        return Text(digit)
            .font(.display(size: 26, .bold, relativeTo: .title2))
            .monospacedDigit()
            .foregroundStyle(AppTheme.navy)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(AppTheme.powderBlue, lineWidth: isCurrent ? 2.5 : 0)
            }
            .animation(.easeOut(duration: 0.15), value: isCurrent)
    }
}

/// "Send a new code" once Supabase allows it, with a countdown until then.
private struct ResendButton: View {
    @EnvironmentObject private var authManager: AuthManager

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = Int(ceil((authManager.resendAvailableAt ?? .distantPast).timeIntervalSince(context.date)))

            if remaining > 0 {
                Text("New code in \(remaining / 60):\(String(format: "%02d", remaining % 60))")
                    .font(.display(.subheadline, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.48))
            } else {
                Button("Send a new code") {
                    Task { await authManager.resendCode() }
                }
                .font(.display(.subheadline, .semibold))
                .foregroundStyle(AppTheme.powderBlue)
            }
        }
    }
}

private struct Shake: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(animatableData * .pi * 4), y: 0))
    }
}

private enum AuthPalette {
    static let warning = Color(red: 1.0, green: 0.77, blue: 0.42)
}

private struct MessageBanner: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)

            Text(text)
                .font(.reading(.footnote))
                .foregroundStyle(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

#Preview {
    AuthView()
        .environmentObject(AuthManager())
}
