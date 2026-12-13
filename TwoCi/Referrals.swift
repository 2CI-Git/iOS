import MessageUI
import SwiftUI
import UIKit

// Referrals: members send friends to the2ci.com through a personal link,
// go.the2ci.com/<name>. The link is made from their first name the first time
// they open "Refer a friend". Sending opens a drafted text or email they can
// change before it goes. The portal counts sends and the friends who click;
// friends' details never leave the phone.

enum ReferralChannel: String {
    case messages, email, shareSheet = "share_sheet"
}

/// A good moment to suggest a referral: right after RSVPing Going, after a
/// 1:1 with Mark, or after posting. Shown at most once a month, and not at all
/// in a month the member already shared their link.
enum ReferralMoment: Equatable {
    case going
    case oneOnOne
    case posted

    var headline: String {
        switch self {
        case .going: "See you there."
        case .oneOnOne: "Hope your 1:1 was a good one."
        case .posted: "Thanks for sharing that."
        }
    }

    var message: String {
        switch self {
        case .going: "Know someone who'd love a room like this? Send them your 2CI link."
        case .oneOnOne: "If someone you know could use the same, send them your 2CI link."
        case .posted: "Know someone who'd add to conversations like this? Send them your 2CI link."
        }
    }
}

extension AppStore {
    static let referralHost = "go.the2ci.com"
    private static let promptGap: TimeInterval = 30 * 86_400

    var referralURL: URL? {
        referralSlug.flatMap { URL(string: "https://\(Self.referralHost)/\($0)") }
    }

    /// The member's link, made the first time they ask for it.
    func loadReferralSlug() async throws {
        if referralSlug != nil { return }
        if isDemo {
            let first = currentMember?.name.split(separator: " ").first.map { $0.lowercased() } ?? "friend"
            referralSlug = first.filter { $0.isLetter || $0.isNumber }
            return
        }
        referralSlug = try await client.rpc("my_referral_slug", as: String.self)
    }

    /// Counts a send for the portal. Never blocks the member.
    func recordReferralShare(_ channel: ReferralChannel) {
        UserDefaults.standard.set(Date.now, forKey: referralKey("lastSharedAt"))
        activity.didAct()
        guard !isDemo else { return }
        Task {
            do {
                try await client.rpc("record_referral_share", params: ["p_channel": .string(channel.rawValue)])
            } catch {
                print("[2CI] Referral share not recorded: \(error)")
            }
        }
    }

    /// Suggests a referral after a good moment, unless one was suggested or
    /// sent in the last month.
    func offerReferral(_ moment: ReferralMoment) {
        #if DEBUG
        if ScreenshotMode.isActive { return }
        #endif
        let defaults = UserDefaults.standard
        let recent = [referralKey("lastPromptAt"), referralKey("lastSharedAt")]
            .compactMap { defaults.object(forKey: $0) as? Date }
            .max()
        if let recent, Date.now.timeIntervalSince(recent) < Self.promptGap { return }
        defaults.set(Date.now, forKey: referralKey("lastPromptAt"))
        Task {
            // Let a closing sheet finish first.
            try? await Task.sleep(for: .seconds(1.2))
            referralMoment = moment
        }
    }

    /// Notices when a 1:1 has just happened. The app only loads upcoming 1:1s,
    /// so it remembers when the next one ends and checks on later loads.
    func noteOneOnOnes() {
        let defaults = UserDefaults.standard
        let key = referralKey("nextOneOnOneEnd")
        let upcoming = oneOnOnes.first { $0.endsAt > .now }
        if let end = defaults.object(forKey: key) as? Date {
            if end <= .now {
                defaults.removeObject(forKey: key)
                if Date.now.timeIntervalSince(end) < 3 * 86_400 { offerReferral(.oneOnOne) }
            } else if upcoming == nil {
                // Cancelled.
                defaults.removeObject(forKey: key)
            }
        }
        if let upcoming { defaults.set(upcoming.endsAt, forKey: key) }
    }

    private func referralKey(_ name: String) -> String {
        "referral.\(name).\(currentMember?.id.uuidString ?? "none")"
    }
}

// MARK: - Drafts

enum ReferralDraft {
    static let emailSubject = "Thought you'd like 2CI"

    static func text(link: URL) -> String {
        "I've been part of The Second Circle Institute (2CI), a small network of senior leaders who meet in cohorts to work on how we lead. I think you'd get a lot out of it. Take a look: \(link.absoluteString)"
    }

    static func email(link: URL, from name: String) -> String {
        let first = name.split(separator: " ").first.map(String.init) ?? ""
        return """
        Hi,

        I've been part of The Second Circle Institute (2CI), a small network of VPs, directors, and other senior leaders just below the C-suite. We meet in cohorts and keep learning from each other in between.

        You came to mind. I think you'd get a lot out of it, and you'd add a lot to it too. You can read more here:

        \(link.absoluteString)

        Happy to tell you more.

        \(first)
        """
    }

    /// For an sms: or mailto: link. Encodes everything but letters and
    /// digits, so "&" and "=" in the draft can't break the link.
    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }
}

// MARK: - You tab

/// The permanent "Refer a friend" spot on the member's own profile.
struct ReferCard: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(AppTheme.brandFill))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Refer a friend")
                        .font(.display(.headline, .semibold))
                        .foregroundStyle(AppTheme.ink)
                    Text("Know someone who belongs in 2CI? Send them your link.")
                        .font(.reading(.subheadline))
                        .foregroundStyle(AppTheme.muted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The sheet

struct ReferSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var errorMessage: String?
    @State private var isComposingText = false
    @State private var isComposingEmail = false
    @State private var isSharing = false
    @State private var copied = false
    @State private var thanked = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Know someone who belongs here?")
                            .font(.display(.title2, .bold))
                            .foregroundStyle(AppTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("2CI grows one trusted introduction at a time. Send a friend your link, and they'll land on the2ci.com to learn more.")
                            .font(.reading(.body))
                            .foregroundStyle(AppTheme.ink.opacity(0.82))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    linkCard

                    VStack(spacing: 10) {
                        sendButton("Send a text", icon: "message.fill", filled: true) { sendText() }
                        sendButton("Send an email", icon: "envelope.fill", filled: false) { sendEmail() }
                        sendButton("More ways to share", icon: "square.and.arrow.up", filled: false) { isSharing = true }
                    }
                    .disabled(store.referralURL == nil)

                    Text(thanked
                         ? "Thank you for spreading the word."
                         : "You'll see the message before it goes, so you can make it your own.")
                        .font(.reading(.footnote))
                        .foregroundStyle(thanked ? AppTheme.accent : AppTheme.muted)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                        .animation(.easeOut(duration: 0.2), value: thanked)
                }
                .padding(20)
            }
            .background(AppTheme.pageBackground)
            .navigationTitle("Refer a friend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task {
            do { try await store.loadReferralSlug() } catch { errorMessage = error.localizedDescription }
        }
        .brandSheet(isPresented: $isComposingText) {
            if let link = store.referralURL {
                MessageComposer(body: ReferralDraft.text(link: link)) { sent in
                    isComposingText = false
                    if sent { didSend(.messages) }
                }
                .ignoresSafeArea()
            }
        }
        .brandSheet(isPresented: $isComposingEmail) {
            if let link = store.referralURL {
                MailComposer(subject: ReferralDraft.emailSubject, body: ReferralDraft.email(link: link, from: store.currentMember?.name ?? "")) { sent in
                    isComposingEmail = false
                    if sent { didSend(.email) }
                }
                .ignoresSafeArea()
            }
        }
        .brandSheet(isPresented: $isSharing) {
            if let link = store.referralURL {
                ActivityView(items: [ReferralDraft.text(link: link)]) { completed in
                    isSharing = false
                    if completed { didSend(.shareSheet) }
                }
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
            }
        }
        .saveErrorAlert($errorMessage)
    }

    private var linkCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("YOUR LINK")
                    .font(.display(.caption2, .semibold))
                    .tracking(1.2)
                    .foregroundStyle(AppTheme.muted)
                if let slug = store.referralSlug {
                    (Text(AppStore.referralHost + "/").foregroundStyle(AppTheme.ink.opacity(0.7))
                        + Text(slug).foregroundStyle(AppTheme.accent))
                        .font(.display(.body, .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else {
                    Text(AppStore.referralHost + "/…")
                        .font(.display(.body, .semibold))
                        .foregroundStyle(AppTheme.muted)
                        .redacted(reason: .placeholder)
                }
            }
            Spacer(minLength: 0)
            Button {
                guard let link = store.referralURL else { return }
                UIPasteboard.general.url = link
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.display(.subheadline, .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .disabled(store.referralURL == nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func sendButton(_ title: String, icon: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.display(.headline, .semibold))
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(filled ? Color.white : AppTheme.accent)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(filled ? AppTheme.brandFill : AppTheme.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(filled ? Color.clear : AppTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func sendText() {
        guard let link = store.referralURL else { return }
        if MFMessageComposeViewController.canSendText() {
            isComposingText = true
        } else if let url = URL(string: "sms:&body=" + ReferralDraft.encode(ReferralDraft.text(link: link))) {
            openURL(url)
            didSend(.messages)
        }
    }

    private func sendEmail() {
        guard let link = store.referralURL else { return }
        if MFMailComposeViewController.canSendMail() {
            isComposingEmail = true
        } else {
            // No Mail account: hand off to whichever mail app they use.
            let body = ReferralDraft.email(link: link, from: store.currentMember?.name ?? "")
            if let url = URL(string: "mailto:?subject=\(ReferralDraft.encode(ReferralDraft.emailSubject))&body=\(ReferralDraft.encode(body))") {
                openURL(url)
                didSend(.email)
            }
        }
    }

    private func didSend(_ channel: ReferralChannel) {
        store.recordReferralShare(channel)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        thanked = true
    }
}

// MARK: - The good-moment card

/// A small card over the tab bar after a good moment. Never blocks anything.
struct ReferralMomentCard: View {
    let moment: ReferralMoment
    let onRefer: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "paperplane.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(AppTheme.brandFill))

            VStack(alignment: .leading, spacing: 4) {
                Text(moment.headline)
                    .font(.display(.subheadline, .semibold))
                    .foregroundStyle(AppTheme.ink)
                Text(moment.message)
                    .font(.reading(.subheadline))
                    .foregroundStyle(AppTheme.ink.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onRefer) {
                    Text("Send your link")
                        .font(.display(.subheadline, .semibold))
                        .foregroundStyle(AppTheme.accent)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }

            Spacer(minLength: 0)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.muted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Not now")
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppTheme.pageBackground)
                .shadow(color: .black.opacity(0.14), radius: 18, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(AppTheme.hairline, lineWidth: 1)
        )
    }
}

// MARK: - System composers

struct MessageComposer: UIViewControllerRepresentable {
    let body: String
    let onFinish: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let controller = MFMessageComposeViewController()
        controller.body = body
        controller.messageComposeDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let onFinish: (Bool) -> Void
        init(onFinish: @escaping (Bool) -> Void) { self.onFinish = onFinish }

        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            onFinish(result == .sent)
        }
    }
}

struct MailComposer: UIViewControllerRepresentable {
    let subject: String
    let body: String
    let onFinish: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.setSubject(subject)
        controller.setMessageBody(body, isHTML: false)
        controller.mailComposeDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onFinish: (Bool) -> Void
        init(onFinish: @escaping (Bool) -> Void) { self.onFinish = onFinish }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            onFinish(result == .sent)
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    let onFinish: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in onFinish(completed) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
