import SwiftUI

struct BrandHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.display(.title, .bold))
                .foregroundStyle(AppTheme.ink)

            Text(subtitle)
                .font(.reading(.subheadline))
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
            .font(.display(.caption, .semibold))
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
            .font(.display(.caption2, .bold))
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
                .font(.display(fixedSize: size * 0.34, .bold))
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

/// A quiet placeholder for an empty list, with one line of direction and, where
/// there's an obvious next step, one button. It settles in gently rather than
/// popping, so an empty screen feels intentional, not broken.
struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    @State private var isShown = false

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 64, height: 64)
                .background(Circle().fill(AppTheme.accent.opacity(0.10)))
                .overlay(Circle().stroke(AppTheme.accent.opacity(0.14), lineWidth: 1))
                .padding(.bottom, 4)
            Text(title)
                .font(.display(.headline, .bold))
                .foregroundStyle(AppTheme.ink)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.reading(.subheadline))
                .foregroundStyle(AppTheme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.display(.subheadline, .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                        .background(Capsule().fill(AppTheme.brandFill))
                }
                .buttonStyle(PressableStyle())
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
        .opacity(isShown ? 1 : 0)
        .offset(y: isShown ? 0 : 8)
        .onAppear {
            withAnimation(.easeOut(duration: 0.35).delay(0.05)) { isShown = true }
        }
    }
}

/// Press feedback for tappable cards and pills: a slight sink and dim that
/// springs back, so a tap feels physical without anything moving around.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
