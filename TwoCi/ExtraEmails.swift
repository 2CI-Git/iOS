import SwiftUI

/// Another address on a member's profile (a work email, a personal one).
/// It counts once they tap the link we email to it; then everyone sees it on
/// their profile, and Calendly bookings made with it show as their 1:1s.
struct ExtraEmail: Identifiable, Hashable {
    let id: UUID
    let memberID: UUID
    let email: String
    let isConfirmed: Bool
}

extension AppStore {
    /// Confirmed extras for anyone, plus the member's own pending ones.
    func loadExtraEmails() async {
        guard !isDemo else { return }
        do {
            let rows = try await client.select([ExtraEmailRow].self, from: "member_emails", query: [
                "select": "id,member_profile_id,email,confirmed_at",
                "order": "created_at.asc"
            ])
            extraEmails = rows.map { ExtraEmail(id: $0.id, memberID: $0.memberProfileId, email: $0.email, isConfirmed: $0.confirmedAt != nil) }
        } catch {
            print("[2CI] Extra emails not loaded: \(error)")
        }
    }

    func otherEmails(of memberID: UUID) -> [String] {
        extraEmails.filter { $0.memberID == memberID && $0.isConfirmed }.map(\.email)
    }

    var myExtraEmails: [ExtraEmail] {
        guard let me = currentMember?.id else { return [] }
        return extraEmails.filter { $0.memberID == me }
    }

    /// Adds an address and emails it a link. Adding one that's still waiting
    /// sends the link again.
    func addExtraEmail(_ email: String) async throws {
        let clean = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if isDemo {
            guard let me = currentMember?.id, !extraEmails.contains(where: { $0.email == clean }) else { return }
            extraEmails.append(ExtraEmail(id: UUID(), memberID: me, email: clean, isConfirmed: false))
            return
        }
        try await client.rpc("add_my_email", params: ["p_email": .string(clean)])
        await loadExtraEmails()
    }

    func removeExtraEmail(_ extra: ExtraEmail) async throws {
        if !isDemo {
            try await client.delete(from: "member_emails", filter: ["id": "eq.\(extra.id.uuidString.lowercased())"], allowNone: true)
        }
        extraEmails.removeAll { $0.id == extra.id }
    }
}

private struct ExtraEmailRow: Decodable {
    let id: UUID
    let memberProfileId: UUID
    let email: String
    let confirmedAt: Date?
}

/// Settings: the address they sign in with, and any others.
struct EmailsSection: View {
    @EnvironmentObject private var store: AppStore
    @State private var isAdding = false
    @State private var draft = ""
    @State private var errorMessage: String?
    @State private var sentTo: String?

    var body: some View {
        Section {
            if let email = store.currentMember?.email {
                LabeledContent("Signed in as", value: email)
            }
            ForEach(store.myExtraEmails) { extra in
                row(extra)
                    .swipeActions {
                        Button("Remove", role: .destructive) {
                            Task {
                                do { try await store.removeExtraEmail(extra) } catch { errorMessage = error.localizedDescription }
                            }
                        }
                    }
            }
            if store.myExtraEmails.count < 3 {
                Button {
                    draft = ""
                    isAdding = true
                } label: {
                    Label("Add another email", systemImage: "plus.circle.fill")
                        .foregroundStyle(AppTheme.accent)
                }
            }
        } header: {
            Text("Your emails")
                .formHeaderStyle()
        } footer: {
            Text("Add a work or personal address you use with 2CI. Members see confirmed emails on your profile, and coaching sessions you book with them show up in Events. You always sign in with your main email.")
                .formFooterStyle()
        }
        .listRowBackground(AppTheme.cardBackground)
        .alert("Add an email", isPresented: $isAdding) {
            TextField("name@company.com", text: $draft)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Send link") { send(draft) }
        } message: {
            Text("We'll email it a link. It shows on your profile once you tap it.")
        }
        .alert("Check your email", isPresented: Binding(get: { sentTo != nil }, set: { if !$0 { sentTo = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("We sent a link to \(sentTo ?? ""). Tap it to confirm. It works for 7 days.")
        }
        .saveErrorAlert($errorMessage)
    }

    private func row(_ extra: ExtraEmail) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(extra.email)
                    .font(.reading(.subheadline))
                    .foregroundStyle(AppTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if extra.isConfirmed {
                    Label("Confirmed", systemImage: "checkmark.seal.fill")
                        .font(.display(.caption, .medium))
                        .foregroundStyle(AppTheme.muted)
                } else {
                    Text("Waiting for you to tap the link")
                        .font(.display(.caption, .medium))
                        .foregroundStyle(AppTheme.accent)
                }
            }
            Spacer(minLength: 8)
            if !extra.isConfirmed {
                Button("Resend") { send(extra.email) }
                    .font(.display(.caption, .semibold))
                    .buttonStyle(.bordered)
                    .tint(AppTheme.accent)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func send(_ email: String) {
        let clean = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        Task {
            do {
                try await store.addExtraEmail(clean)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                sentTo = clean.lowercased()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
