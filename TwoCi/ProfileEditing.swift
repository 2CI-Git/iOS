import MapKit
import SwiftUI

// MARK: - City search

/// Search-as-you-type over Apple's place data, so every city is spelled the
/// same way and carries its state, county, and coordinates. The county is what
/// the database later uses to group cities into metro areas.
@MainActor
final class CitySearchModel: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var query = "" {
        didSet { completer.queryFragment = query }
    }
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    @Published private(set) var isResolving = false

    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address
        completer.pointOfInterestFilter = .excludingAll
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let completions = completer.results
        Task { @MainActor in
            // Cities, not street addresses: Apple returns cities with no digits.
            self.results = Array(completions.filter { !$0.title.contains(where: \.isNumber) }.prefix(6))
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in self.results = [] }
    }

    struct Place: Equatable {
        let city: String
        let state: String
        let county: String
        let latitude: Double
        let longitude: Double
    }

    func resolve(_ completion: MKLocalSearchCompletion) async -> Place? {
        isResolving = true
        defer { isResolving = false }

        let search = MKLocalSearch(request: MKLocalSearch.Request(completion: completion))
        guard let item = try? await search.start().mapItems.first else { return nil }
        let placemark = item.placemark

        return Place(
            city: placemark.locality ?? completion.title.components(separatedBy: ",").first ?? completion.title,
            state: placemark.administrativeArea ?? "",
            county: placemark.subAdministrativeArea ?? "",
            latitude: placemark.coordinate.latitude,
            longitude: placemark.coordinate.longitude
        )
    }
}

struct CityPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = CitySearchModel()
    let onPick: (CitySearchModel.Place) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.results, id: \.self) { result in
                    Button {
                        Task {
                            if let place = await model.resolve(result) {
                                onPick(place)
                                dismiss()
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(result.title)
                                .foregroundStyle(AppTheme.ink)
                            if !result.subtitle.isEmpty {
                                Text(result.subtitle)
                                    .font(.display(.caption, .medium))
                                    .foregroundStyle(AppTheme.muted)
                            }
                        }
                    }
                }
            }
            .overlay {
                if model.isResolving {
                    ProgressView()
                } else if model.query.isEmpty {
                    EmptyStateView(systemImage: "mappin.and.ellipse", title: "Where are you based?", message: "Start typing your city.")
                }
            }
            .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "City")
            .navigationTitle("Your city")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Pick lists

/// Choose up to `limit` items from a fixed list. Picking one more than the
/// limit is blocked with a gentle note rather than silently dropping one.
struct PickListView<Item: Identifiable & Hashable>: View {
    let options: [Item]
    let limit: Int
    let name: (Item) -> String
    @Binding var selection: [Item]
    @State private var showsLimitNote = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(options) { option in
                let isSelected = selection.contains(option)
                Button {
                    toggle(option)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.muted.opacity(0.6))
                        Text(name(option))
                            .font(.display(.callout, isSelected ? .semibold : .medium))
                            .foregroundStyle(AppTheme.ink)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 14)
                    .background(isSelected ? AppTheme.accent.opacity(0.10) : AppTheme.field.opacity(0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(isSelected ? AppTheme.accent.opacity(0.5) : AppTheme.hairline, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .sensoryFeedback(.selection, trigger: isSelected)
            }

            Text(showsLimitNote ? "You can pick up to \(limit). Unpick one to choose another." : "\(selection.count) of \(limit) picked")
                .font(.reading(.footnote))
                .foregroundStyle(showsLimitNote ? AppTheme.accent : AppTheme.muted)
                .animation(.easeOut(duration: 0.2), value: showsLimitNote)
        }
    }

    private func toggle(_ option: Item) {
        if let index = selection.firstIndex(of: option) {
            selection.remove(at: index)
            showsLimitNote = false
        } else if selection.count < limit {
            selection.append(option)
        } else {
            showsLimitNote = true
        }
    }
}

// MARK: - Profile form

/// The editable profile fields, shared by the onboarding wizard and the edit
/// screen so both save exactly the same things.
struct ProfileFieldsForm: View {
    @Binding var draft: Member
    @State private var isPickingCity = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabeledField("Name") {
                TextField("Your name", text: $draft.name)
                    .textContentType(.name)
            }
            LabeledField("Title") {
                TextField("VP of Operations", text: $draft.title)
                    .textContentType(.jobTitle)
            }
            LabeledField("Company") {
                TextField("Company", text: $draft.company)
                    .textContentType(.organizationName)
            }
            LabeledField("Function") {
                TextField("Operations, Product, Sales…", text: $draft.function)
            }
            LabeledField("City") {
                Button {
                    isPickingCity = true
                } label: {
                    HStack {
                        Text(draft.place.isEmpty ? "Choose your city" : draft.place)
                            .foregroundStyle(draft.place.isEmpty ? AppTheme.muted : AppTheme.ink)
                        Spacer()
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(AppTheme.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            LabeledField("One line about you", optional: true) {
                TextField("What you'd want a new member to know", text: $draft.headline, axis: .vertical)
                    .font(.reading(.body))
                    .lineLimit(1...3)
            }
            LabeledField("LinkedIn profile", optional: true) {
                TextField("linkedin.com/in/…", text: $draft.linkedinURL)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        }
        .brandSheet(isPresented: $isPickingCity) {
            CityPickerView { place in
                draft.city = place.city
                draft.state = place.state
                draft.county = place.county
                draft.latitude = place.latitude
                draft.longitude = place.longitude
            }
        }
    }

    /// True when the fields every member needs are filled in.
    static func isComplete(_ member: Member) -> Bool {
        !member.name.trimmed.isEmpty && !member.title.trimmed.isEmpty && !member.company.trimmed.isEmpty && !member.city.trimmed.isEmpty
    }

    /// Adds https:// to a bare LinkedIn address so it opens as a link.
    static func normalizedLinkedIn(_ value: String) -> String {
        let trimmed = value.trimmed
        guard !trimmed.isEmpty, !trimmed.lowercased().hasPrefix("http") else { return trimmed }
        return "https://\(trimmed)"
    }
}

struct LabeledField<Content: View>: View {
    let label: String
    var optional = false
    let content: Content

    init(_ label: String, optional: Bool = false, @ViewBuilder content: () -> Content) {
        self.label = label
        self.optional = optional
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.display(.caption, .semibold))
                    .foregroundStyle(AppTheme.muted)
                if optional {
                    Text("optional")
                        .font(.display(.caption, .medium))
                        .foregroundStyle(AppTheme.muted.opacity(0.7))
                }
            }
            content
                .padding(12)
                .background(AppTheme.field)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(AppTheme.hairline, lineWidth: 1)
                )
        }
    }
}

/// Phone number plus the "hide my phone" switch.
struct PhoneFields: View {
    @Binding var phone: String
    @Binding var hidePhone: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledField("Mobile", optional: true) {
                TextField("(555) 555-0100", text: $phone)
                    .textContentType(.telephoneNumber)
                    .keyboardType(.phonePad)
            }
            Toggle(isOn: $hidePhone) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hide my phone")
                        .font(.display(.subheadline, .semibold))
                    Text(hidePhone ? "Only you and Mark can see it." : "Members can call or text you from the directory.")
                        .font(.display(.caption, .medium))
                        .foregroundStyle(AppTheme.muted)
                }
            }
            .tint(AppTheme.accent)
        }
    }
}
