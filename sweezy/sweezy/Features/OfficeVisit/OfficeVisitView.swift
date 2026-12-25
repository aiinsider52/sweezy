import MapKit
import SwiftUI

/// Ticks on "what to bring", kept per office on this device.
final class OfficeChecklistStore: ObservableObject {
    static let shared = OfficeChecklistStore()
    private let defaults: UserDefaults
    private let key = "office_visit.checked"
    @Published private(set) var checked: [String: Set<Int>] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.dictionary(forKey: key) as? [String: [Int]] {
            checked = raw.mapValues(Set.init)
        }
    }

    func isChecked(_ office: String, _ index: Int) -> Bool { checked[office]?.contains(index) ?? false }

    func toggle(_ office: String, _ index: Int) {
        var set = checked[office] ?? []
        if set.contains(index) { set.remove(index) } else { set.insert(index) }
        checked[office] = set
        persist()
    }

    func reset(_ office: String) {
        checked[office] = nil
        persist()
    }

    func removeAll() {
        checked = [:]
        persist()
    }

    func count(_ office: String) -> Int { checked[office]?.count ?? 0 }

    private func persist() {
        defaults.set(checked.mapValues { Array($0).sorted() }, forKey: key)
    }
}

/// "Іду в установу": pick the office, see what to bring, what to say in German and how to get there.
/// All content is bundled, so it works in a basement waiting room without signal.
struct OfficeVisitView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @State private var country: ResidenceCountry

    init(country: ResidenceCountry) {
        _country = State(initialValue: country)
    }

    var body: some View {
        ZStack {
            JourneyPageBackground()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        EditorialKicker(text: "office.kicker".localized)
                        Text("office.title".localized)
                            .font(Editorial.display(30))
                            .foregroundColor(JourneyVisual.primaryText)
                        Text("office.subtitle".localized)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Picker("office.country".localized, selection: $country) {
                        ForEach(ResidenceCountry.allCases) { item in
                            Text(item.name).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("office.countryPicker")

                    VStack(spacing: 0) {
                        let offices = OfficeVisitCatalog.offices(for: country)
                        ForEach(Array(offices.enumerated()), id: \.element.id) { index, office in
                            NavigationLink {
                                OfficeDetailView(office: office).environmentObject(appContainer)
                            } label: {
                                OfficeRow(office: office, showsDivider: index < offices.count - 1)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("office.row.\(office.id)")
                        }
                    }

                    Label("office.offline_note".localized, systemImage: "wifi.slash")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .padding(.top, 4)
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.top, 8)
                .padding(.bottom, 128)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("office.screen")
        .onAppear { appContainer.telemetry.track(.officeVisitOpened, source: "office_visit", meta: ["country": country.rawValue]) }
    }
}

private struct OfficeRow: View {
    let office: OfficeGuide
    var showsDivider = true
    @ObservedObject private var store = OfficeChecklistStore.shared

    var body: some View {
        let done = store.count(office.id)
        EditorialRow(
            icon: office.icon,
            title: office.title.text,
            subtitle: done > 0
                ? "\(office.nativeName) · " + "office.ready_count".localized(with: done, office.documents.count)
                : office.nativeName,
            showsDivider: showsDivider
        )
    }
}

struct OfficeDetailView: View {
    let office: OfficeGuide
    @EnvironmentObject private var appContainer: AppContainer
    @ObservedObject private var store = OfficeChecklistStore.shared
    @StateObject private var reader = ReadAloud()
    @State private var speakingPhrase: String?
    @State private var showDatePicker = false
    @State private var visitDate = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
    @State private var savedVisit = false
    @State private var shownPhrase: OfficePhrase?

    var body: some View {
        ZStack {
            JourneyPageBackground()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    actionsRow
                    documents
                    phrases
                    tips
                    Link(destination: office.sourceURL) {
                        Label("office.source".localized, systemImage: "arrow.up.right.square")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(JourneyVisual.secondaryText)
                    }
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.top, 8)
                .padding(.bottom, 128)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("office.detail")
        .onChange(of: reader.isSpeaking) { _, speaking in if !speaking { speakingPhrase = nil } }
        .onDisappear { reader.stop() }
        .sheet(isPresented: $showDatePicker) { visitSheet }
        .fullScreenCover(item: $shownPhrase) { phrase in
            ShowToClerkView(phrase: phrase) { shownPhrase = nil }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            EditorialKicker(text: office.nativeName)
            Text(office.title.text)
                .font(Editorial.display(28))
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(office.purpose.text)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
    }

    private var actionsRow: some View {
        HStack(spacing: 10) {
            Button { openMaps() } label: {
                Label("office.map".localized, systemImage: "map.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
            }
            .accessibilityIdentifier("office.openMap")
            Button { showDatePicker = true } label: {
                Label(savedVisit ? "office.visit.saved".localized : "office.visit.add".localized,
                      systemImage: savedVisit ? "checkmark.circle.fill" : "bell.badge.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Theme.Colors.card)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(JourneyVisual.primaryText, in: Capsule())
            }
            .disabled(savedVisit)
            .accessibilityIdentifier("office.addVisit")
        }
    }

    private var documents: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionTitle("office.section.documents".localized)
                Spacer()
                Text("office.ready_count".localized(with: store.count(office.id), office.documents.count))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(JourneyVisual.secondaryText)
                if store.count(office.id) > 0 {
                    Button("office.reset".localized) { store.reset(office.id) }
                        .font(.system(size: 12, weight: .bold))
                        .accessibilityIdentifier("office.reset")
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(office.documents.enumerated()), id: \.offset) { index, document in
                    Button { withAnimation(.easeOut(duration: 0.15)) { store.toggle(office.id, index) } } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: store.isChecked(office.id, index) ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(store.isChecked(office.id, index) ? JourneyVisual.accentText : JourneyVisual.secondaryText)
                            Text(document.text)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(JourneyVisual.primaryText)
                                .strikethrough(store.isChecked(office.id, index), color: JourneyVisual.secondaryText)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("office.doc.\(index)")
                    .accessibilityAddTraits(store.isChecked(office.id, index) ? .isSelected : [])
                    if index < office.documents.count - 1 { Divider() }
                }
            }
            Text("office.documents_note".localized)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
        }
    }

    private var phrases: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("office.section.phrases".localized)
            ForEach(office.allPhrases) { phrase in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(phrase.german)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        if AppLanguage.current != .de {
                            Text(phrase.meaning.text)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(JourneyVisual.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 4)
                    VStack(spacing: 8) {
                        Button {
                            if speakingPhrase == phrase.id {
                                reader.stop()
                            } else {
                                speakingPhrase = phrase.id
                                reader.speak(phrase.german, languageCode: office.speechLanguage)
                            }
                        } label: {
                            Image(systemName: speakingPhrase == phrase.id ? "stop.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.black)
                                .frame(width: 38, height: 38)
                                .background(JourneyVisual.lime, in: Circle())
                        }
                        .accessibilityLabel("read_aloud.listen".localized)
                        Button { shownPhrase = phrase } label: {
                            Image(systemName: "text.magnifyingglass")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(JourneyVisual.primaryText)
                                .frame(width: 38, height: 38)
                                .background(JourneyVisual.softSurface, in: Circle())
                        }
                        .accessibilityLabel("office.show_clerk".localized)
                    }
                }
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) { Divider() }
            }
        }
    }

    private var tips: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("office.section.tips".localized)
            ForEach(office.tips, id: \.self) { tip in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lightbulb.fill").foregroundColor(Theme.Colors.warning)
                    Text(tip.text)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var visitSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("office.visit.when".localized)
                    .font(.system(size: 20, weight: .bold))
                DatePicker("office.visit.date".localized, selection: $visitDate, in: Date()..., displayedComponents: [.date])
                    .datePickerStyle(.graphical)
                Button {
                    saveVisit()
                } label: {
                    Text("office.visit.save".localized)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(JourneyVisual.lime, in: Capsule())
                        .festiveSnow(cornerRadius: 25)
                }
                .accessibilityIdentifier("office.saveVisit")
                Spacer()
            }
            .padding(20)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel".localized) { showDatePicker = false }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 15, weight: .black))
            .tracking(0.6)
            .foregroundColor(JourneyVisual.primaryText)
            .accessibilityAddTraits(.isHeader)
    }

    private func saveVisit() {
        appContainer.lifeAdmin.saveDeadline(kind: .other, title: "office.visit.deadline_title".localized(with: office.mapQuery), date: visitDate)
        appContainer.telemetry.track(.officeVisitScheduled, source: "office_visit", meta: ["office": office.id])
        savedVisit = true
        showDatePicker = false
        Task { @MainActor in
            let service = appContainer.notificationService
            await service.refreshAuthorizationStatus()
            if service.authorizationStatus == .notDetermined { _ = await service.requestPermission() }
            appContainer.lifeAdmin.scheduleReminderSync()
        }
    }

    private func openMaps() {
        appContainer.telemetry.track(.officeVisitMapOpened, source: "office_visit", meta: ["office": office.id])
        var components = URLComponents(string: "http://maps.apple.com/")!
        components.queryItems = [URLQueryItem(name: "q", value: office.mapQuery)]
        if let url = components.url { UIApplication.shared.open(url) }
    }
}

/// A phrase in large type to hold up to the clerk's window.
private struct ShowToClerkView: View {
    let phrase: OfficePhrase
    let dismiss: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.white.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                Spacer()
                Text(phrase.german)
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundColor(.black)
                    .minimumScaleFactor(0.5)
                if AppLanguage.current != .de {
                    Text(phrase.meaning.text)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(.black.opacity(0.55))
                }
                Spacer()
            }
            .padding(28)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 44, height: 44)
                    .background(Color.black.opacity(0.07), in: Circle())
            }
            .padding(20)
            .accessibilityLabel("common.close".localized)
        }
        .onTapGesture(perform: dismiss)
    }
}
