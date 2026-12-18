import SwiftUI

/// Bottom card for one German term: headword, translation, plain explanation,
/// pronunciation and "add to my words".
struct GlossaryTermSheet: View {
    let term: GlossaryTerm
    let country: ResidenceCountry
    @ObservedObject private var vocabulary = VocabularyStore.shared

    private var languageCode: String { AppLanguage.current.rawValue }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(term.headword)
                    .font(.system(size: 24, weight: .heavy))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            Text(term.translation(languageCode: languageCode))
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(JourneyVisual.lime)
            if languageCode != "en" {
                Text(term.explanation)
                    .font(.system(size: 15))
                    .foregroundColor(.white.opacity(0.86))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button {
                    GermanPronouncer.shared.speak(term.term, country: country)
                } label: {
                    Label("glossary.pronounce".localized, systemImage: "speaker.wave.2.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .overlay(Capsule().stroke(.white.opacity(0.28), lineWidth: 1))
                }
                .accessibilityIdentifier("glossary.pronounce")

                Button {
                    vocabulary.toggle(term)
                } label: {
                    Label(
                        vocabulary.contains(term) ? "glossary.saved".localized : "glossary.save".localized,
                        systemImage: vocabulary.contains(term) ? "checkmark" : "plus"
                    )
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(JourneyVisual.lime, in: Capsule())
                }
                .accessibilityIdentifier("glossary.save")
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JourneyVisual.black.ignoresSafeArea())
        .presentationDetents([.height(320), .medium])
        .presentationDragIndicator(.visible)
        .presentationBackground(JourneyVisual.black)
        .accessibilityIdentifier("glossary.sheet")
    }
}

/// "German words here · 6": chips for the terms found in an article.
struct GlossaryChips: View {
    let terms: [GlossaryTerm]
    let onSelect: (GlossaryTerm) -> Void
    var onShowAll: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EditorialSectionHeader(
                title: "glossary.here".localized(with: terms.count),
                actionTitle: onShowAll == nil ? nil : "glossary.all_words".localized,
                action: onShowAll
            )
            FlowLayout(spacing: 6) {
                ForEach(terms) { term in
                    Button { onSelect(term) } label: {
                        Text(term.term)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 32)
                            .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(term.translation(languageCode: AppLanguage.current.rawValue))
                }
            }
        }
        .accessibilityIdentifier("glossary.chips")
    }
}

/// Searchable list of all terms, with the user's saved words first.
struct GlossaryView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @ObservedObject private var vocabulary = VocabularyStore.shared
    @State private var query = ""
    @State private var selected: GlossaryTerm?

    private var country: ResidenceCountry {
        appContainer.userProfile?.country ?? ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland
    }

    private var languageCode: String { AppLanguage.current.rawValue }

    private var filtered: [GlossaryTerm] {
        let base = GlossaryCatalog.terms.filter { $0.applies(to: country) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }
        return base.filter {
            $0.term.localizedCaseInsensitiveContains(trimmed)
                || $0.uk.localizedCaseInsensitiveContains(trimmed)
                || $0.en.localizedCaseInsensitiveContains(trimmed)
                || $0.forms.contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    EditorialKicker(text: "holidays.kicker".localized)
                    Text("glossary.title".localized)
                        .font(Editorial.display(30))
                        .foregroundColor(JourneyVisual.primaryText)
                    Text("glossary.subtitle".localized(with: GlossaryCatalog.terms.filter { $0.applies(to: country) }.count))
                        .font(.system(size: 14))
                        .foregroundColor(JourneyVisual.secondaryText)
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            let saved = vocabulary.savedTerms.filter { $0.applies(to: country) }
            if query.isEmpty, !saved.isEmpty {
                Section("glossary.my_words".localized) {
                    ForEach(saved) { row($0) }
                }
            }
            Section(query.isEmpty ? "glossary.all".localized : "") {
                ForEach(filtered) { row($0) }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .searchable(text: $query, prompt: "glossary.search".localized)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selected) { term in
            GlossaryTermSheet(term: term, country: country)
        }
        .accessibilityIdentifier("glossary.screen")
    }

    private func row(_ term: GlossaryTerm) -> some View {
        Button { selected = term } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(term.headword)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                Text(term.translation(languageCode: languageCode))
                    .font(.system(size: 13))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
    }
}
