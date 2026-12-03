import SwiftUI

struct BrandHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title.bold())
                .foregroundStyle(AppTheme.ink)

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LabelChip: View {
    let text: String
    var isSelected = false

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(isSelected ? AppTheme.onSelectedFill : AppTheme.strong)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isSelected ? AppTheme.selectedFill : AppTheme.chipFill)
            .clipShape(Capsule())
    }
}

struct RoleBadge: View {
    let role: MemberRole

    var body: some View {
        Text(role.rawValue)
            .font(.caption2.weight(.bold))
            .foregroundStyle(role == .council ? AppTheme.council : AppTheme.strong)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(role == .council ? AppTheme.council.opacity(0.14) : AppTheme.chipFill)
            .clipShape(Capsule())
    }
}

struct AvatarView: View {
    let member: Member
    var size: CGFloat = 48

    private var initials: String {
        member.name
            .split(separator: " ")
            .prefix(2)
            .compactMap { $0.first }
            .map(String.init)
            .joined()
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(member.role == .council ? AppTheme.councilFill : AppTheme.avatarFill)

            Text(initials)
                .font(.system(size: size * 0.34, weight: .bold))
                .foregroundStyle(.white)

            if let url = URL(string: member.avatarURL), !member.avatarURL.isEmpty {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .stroke(AppTheme.cardBackground, lineWidth: max(1, size * 0.035))
        )
        .accessibilityHidden(true)
    }
}

/// Shows a failed save as an alert. Bind it to an optional error message.
struct SaveErrorAlert: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.alert(
            "Couldn't save",
            isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }
}

extension View {
    func saveErrorAlert(_ message: Binding<String?>) -> some View {
        modifier(SaveErrorAlert(message: message))
    }
}

/// A quiet placeholder for an empty list, with one line of direction.
struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(AppTheme.strong.opacity(0.5))
            Text(title)
                .font(.headline)
                .foregroundStyle(AppTheme.ink)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 24)
    }
}

func displayPlace(_ value: String) -> String {
    value.localizedCaseInsensitiveContains("scottsdale") ? "🌵 \(value)" : value
}
