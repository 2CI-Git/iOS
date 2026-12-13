import SwiftUI
import UIKit

// MARK: - What gets sent

/// How the member opened the feedback sheet. Stored so Mark can tell a
/// shake-to-report from a deliberate note.
enum FeedbackSource: String {
    case menu
    case shake
    /// "Ask to delete my account" in Settings. Arrives on the portal's
    /// Feedback page like any note, so Mark sees it and can act on it.
    case accountDeletion = "account_deletion"
}

/// The context sent with every note: which build, which OS, which phone.
enum FeedbackContext {
    /// "1.0 (4)": marketing version and build number.
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// "iOS 18.2"
    static var osVersion: String {
        "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
    }

    /// The hardware model, such as "iPhone16,1". The simulator reports the
    /// model it is pretending to be.
    static var device: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return "\(simulated) (Simulator)"
        }
        var system = utsname()
        uname(&system)
        let identifier = withUnsafeBytes(of: &system.machine) { buffer in
            String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return identifier.isEmpty ? UIDevice.current.model : identifier
    }
}

// MARK: - The sheet

/// A short note to Mark. Named, no screenshots, and no reply in the app:
/// Mark answers by email or text when it needs one.
struct FeedbackView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore

    let screen: String
    let source: FeedbackSource

    @State private var text = ""
    @State private var isSending = false
    @State private var isSent = false
    @State private var errorMessage: String?
    @FocusState private var isFocused: Bool

    static let maxLength = 4000

    private var canSend: Bool {
        !text.trimmed.isEmpty && text.count <= Self.maxLength && !isSending
    }

    var body: some View {
        NavigationStack {
            Group {
                if isSent {
                    sentView
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    form
                }
            }
            .animation(.easeOut(duration: 0.25), value: isSent)
            .background(AppTheme.pageBackground)
            .navigationTitle(isSent ? "" : "Send feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isSent {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .disabled(isSending)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if isSending {
                            ProgressView()
                        } else {
                            Button("Send") { Task { await send() } }
                                .fontWeight(.semibold)
                                .disabled(!canSend)
                        }
                    }
                }
            }
            .interactiveDismissDisabled(isSending || (!isSent && !text.trimmed.isEmpty))
            .saveErrorAlert($errorMessage)
        }
        .presentationDragIndicator(.visible)
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("What's working, what isn't, what you wish 2CI did. Mark reads every note and will get back to you by email or text if it needs a reply.")
                    .font(.reading(.subheadline))
                    .foregroundStyle(AppTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Tell Mark what's on your mind")
                            .font(.reading(.body))
                            .foregroundStyle(AppTheme.muted.opacity(0.7))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $text)
                        .font(.reading(.body))
                        .focused($isFocused)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 180)
                }
                .padding(8)
                .background(AppTheme.field)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(isFocused ? AppTheme.accent.opacity(0.5) : AppTheme.hairline, lineWidth: 1)
                )
                .animation(.easeOut(duration: 0.15), value: isFocused)

                HStack(alignment: .firstTextBaseline) {
                    Label(sentWithLine, systemImage: "info.circle")
                        .font(.display(.caption, .medium))
                        .foregroundStyle(AppTheme.muted)
                    Spacer(minLength: 8)
                    if text.count > Self.maxLength - 200 {
                        Text("\(Self.maxLength - text.count)")
                            .font(.display(.caption, .medium).monospacedDigit())
                            .foregroundStyle(text.count > Self.maxLength ? AppTheme.accent : AppTheme.muted)
                    }
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { isFocused = true }
    }

    private var sentWithLine: String {
        "Sent with your name, the \(screen) screen, and app version \(FeedbackContext.appVersion)."
    }

    private var sentView: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 48, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .symbolEffect(.bounce, value: isSent)
            Text(thanksTitle)
                .font(.display(.title3, .bold))
                .foregroundStyle(AppTheme.ink)
            Text("Mark has it. If it needs a reply, he'll be in touch by email or text.")
                .font(.reading(.callout))
                .foregroundStyle(AppTheme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                dismiss()
            } label: {
                Text("Done")
                    .font(.display(.headline, .semibold))
                    .frame(maxWidth: .infinity, minHeight: 22)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.brandFill)
            .padding(.top, 10)
        }
        .padding(32)
        .frame(maxWidth: 420, maxHeight: .infinity)
        .sensoryFeedback(.success, trigger: isSent)
    }

    private var thanksTitle: String {
        let first = store.currentMember?.name.split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? "Thank you" : "Thank you, \(first)"
    }

    private func send() async {
        guard canSend else { return }
        isSending = true
        defer { isSending = false }
        do {
            try await store.sendFeedback(text, screen: screen, source: source)
            isFocused = false
            isSent = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Shake to report

extension Notification.Name {
    static let deviceDidShake = Notification.Name("TwoCiDeviceDidShake")
}

extension UIWindow {
    /// UIKit sends shakes up the responder chain; the window is the last
    /// stop, so this fires only when nothing else (like Undo Typing) used it.
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            NotificationCenter.default.post(name: .deviceDidShake, object: nil)
        }
        super.motionEnded(motion, with: event)
    }
}

/// Shake the phone, get asked whether to send feedback, and only then see
/// the sheet. Nothing opens without that yes.
struct ShakeToReport: ViewModifier {
    let screen: String

    @State private var isAsking = false
    @State private var isComposing = false

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .deviceDidShake)) { _ in
                guard !isComposing else { return }
                isAsking = true
            }
            .confirmationDialog("Send feedback?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Send feedback") { isComposing = true }
                Button("Not now", role: .cancel) {}
            } message: {
                Text("Shaking your phone opens a note to Mark about the \(screen) screen.")
            }
            .brandSheet(isPresented: $isComposing) {
                FeedbackView(screen: screen, source: .shake)
            }
    }
}

extension View {
    func shakeToReport(screen: String) -> some View {
        modifier(ShakeToReport(screen: screen))
    }
}
