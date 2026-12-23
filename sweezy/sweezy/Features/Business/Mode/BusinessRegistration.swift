import SwiftUI
import CoreLocation

/// The invitation and three short steps. The shop on top is the progress: the first answer hangs up the trade sign,
/// the name lights the big one, the address turns the lights on inside.
struct BusinessRegistration: View {
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.businessScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    @State private var step = 0
    /// The lights already came on during the switch of modes; without it the shop wakes up here.
    @State private var startsDark = false
    @State private var page = BusinessProfilePayload()
    @State private var address = ""
    @State private var contact = ""
    @State private var isWorking = false
    @FocusState private var field: Field?

    private enum Field { case name, about, address, person, contact }

    private static let categories: [BusinessCategory] = [
        .beauty, .food, .health, .legal, .translation, .finance, .education, .it,
        .repair, .cleaning, .moving, .auto, .retail, .events, .community, .other
    ]
    static let nameLimit = 26

    var body: some View {
        ZStack {
            if step == 0 {
                welcome.transition(.opacity)
            } else {
                steps.transition(.opacity)
            }
        }
        .onAppear {
            startsDark = store.wipe == nil
            prefill()
        }
        .onDisappear {
            guard step > 0, !isWorking, !store.hasBusiness || store.stage == .draft else { return }
            gather()
            store.unfinishedPage = page
        }
    }

    // MARK: Invitation

    private var welcome: some View {
        GeometryReader { geometry in
            let top = geometry.safeAreaInsets.top
            ZStack(alignment: .topLeading) {
                Color(red: 0.043, green: 0.047, blue: 0.04).ignoresSafeArea()
                BusinessNight(ground: 302 * scale + top)
                    .ignoresSafeArea()
                BusinessShop(name: "bm.sample_name".localized, category: .beauty, width: 360 * scale, ignites: startsDark)
                    .offset(x: 2 * scale, y: 58 * scale)
                SweezyCompanionPicture(pose: .welcome)
                    .frame(width: 156 * scale)
                    .frame(height: 168 * scale, alignment: .top)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.84), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .businessPop(delay: 0.3)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(x: 14 * scale, y: 146 * scale)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer()
                        Button("bm.welcome.later".localized) { store.switchMode(toBusiness: false, from: CGPoint(x: geometry.size.width - 50, y: top + 22), animated: !reduceMotion) }
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(BusinessInk.onCard)
                            .frame(minWidth: 60, minHeight: 44)
                            .accessibilityIdentifier("business.welcome.later")
                    }
                    Spacer(minLength: 300 * scale)
                    BusinessHeading(first: "bm.welcome.title1".localized, marked: "bm.welcome.title2".localized, size: 35)
                    HStack(alignment: .top, spacing: 10) {
                        promise("storefront", JourneyCategoryPalette.lime, "bm.welcome.page")
                        promise("mappin.and.ellipse", JourneyCategoryPalette.sky, "bm.welcome.map")
                        promise("calendar", JourneyCategoryPalette.teal, "bm.welcome.booking")
                    }
                    .padding(.top, 30)
                    .businessRise(3)
                    Spacer(minLength: 16)
                    Text("bm.welcome.free".localized)
                        .font(.system(size: 15))
                        .foregroundStyle(BusinessInk.onCard)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 16)
                    BusinessPrimaryButton(title: "bm.welcome.start".localized, trailingIcon: "arrow.right", hasSnow: true) { go(to: 1) }
                        .accessibilityIdentifier("business.welcome.start")
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .environment(\.colorScheme, .dark)
        // A dark clock on a night sky cannot be read, and the invitation is a full-screen poster anyway.
        .statusBarHidden()
    }

    private func promise(_ icon: String, _ swatch: JourneyCategorySwatch, _ key: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(swatch.ink)
                .frame(width: 56, height: 56)
                .background(swatch.fill, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                .environment(\.colorScheme, .light)
            Text(key.localized)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: Steps

    private var steps: some View {
        VStack(spacing: 0) {
            header
            shopCard
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    switch step {
                    case 1: trade
                    case 2: sign
                    default: place
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 20)
                .id(step)
            }
            .scrollDismissesKeyboard(.interactively)
            footer
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: field == nil)
    }

    private var header: some View {
        HStack(spacing: 14) {
            BusinessRoundButton(icon: "arrow.left", label: "common.back".localized) { go(to: step - 1) }
            HStack(spacing: 6) {
                ForEach(1...3, id: \.self) { index in
                    Capsule()
                        .fill(JourneyVisual.softBorder)
                        .overlay(alignment: .leading) {
                            GeometryReader { bar in
                                Capsule().fill(JourneyVisual.lime).frame(width: index <= step ? bar.size.width : 0)
                            }
                        }
                        .frame(height: 6)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: step)
            Text("bm.reg.step".localized(with: "\(step)"))
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(JourneyVisual.secondaryText)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    /// Where the camera looks at each step, on the 350-point wide card of the mockup.
    private var camera: (x: CGFloat, y: CGFloat, zoom: CGFloat) {
        switch step {
        case 1: return (44, 9, 0.27)
        case 2: return (-54, 6, 0.51)
        default: return (-168, -112, 0.53)
        }
    }

    private var shopCard: some View {
        GeometryReader { geometry in
            let k = geometry.size.width / 350
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [BusinessPalette.skyTop, BusinessPalette.skyBottom], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.78))
                if festiveDecor && FestiveSeason.isSeasonNow {
                    BusinessHills(landscape: BusinessHills.card, moves: !reduceMotion).frame(height: 180)
                }
                BusinessShop(
                    name: page.displayName,
                    category: category,
                    address: step == 3 ? address : nil,
                    lights: BusinessShopLights(sign: hasName, windows: hasPlace && step == 3),
                    width: 900 * 0.53 * k
                )
                .scaleEffect(camera.zoom / 0.53, anchor: .topLeading)
                .offset(x: camera.x * k, y: camera.y * k)
                .animation(reduceMotion ? nil : .timingCurve(0.5, 0, 0.15, 1, duration: 0.95), value: step)
                if festiveDecor && FestiveSeason.isSeasonNow {
                    FestiveFlakes(moves: !reduceMotion)
                }
            }
        }
        // With the keyboard open the sign stays in sight and the fields get the room.
        .frame(height: field == nil ? 180 : 116)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 20)
        .accessibilityHidden(true)
    }

    private var footer: some View {
        BusinessPrimaryButton(
            title: step == 3 ? "bm.reg.send".localized : "bm.reg.next".localized,
            trailingIcon: step == 3 ? nil : "arrow.right",
            isEnabled: isStepReady,
            isBusy: isWorking
        ) { step == 3 ? send() : go(to: step + 1) }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(JourneyVisual.pageBackground)
        .accessibilityIdentifier("business.reg.next")
    }

    private var trade: some View {
        VStack(alignment: .leading, spacing: 14) {
            BusinessTitle(text: "bm.reg.trade.title".localized, size: 32).businessRise()
            BusinessSegments(
                titles: BusinessKind.allCases.map { "bm.kind.\($0.rawValue)".localized },
                selection: BusinessKind.allCases.firstIndex { $0.rawValue == page.kind } ?? 0
            ) { index, _ in
                page.kind = BusinessKind.allCases[index].rawValue
                if BusinessKind.allCases[index] == .club { page.category = BusinessCategory.community.rawValue }
                else if page.category == BusinessCategory.community.rawValue { page.category = BusinessCategory.other.rawValue }
            }
            .businessRise(1)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(shownCategories) { categoryTile($0) }
            }
            .businessRise(2)
        }
    }

    private var shownCategories: [BusinessCategory] {
        var list = Self.categories
        // A club, or a page filled in earlier with one of the rarer trades.
        if !list.contains(category) { list[list.count - 1] = category }
        return list
    }

    private func categoryTile(_ item: BusinessCategory) -> some View {
        let isOn = item == category
        return Button { page.category = item.rawValue } label: {
            VStack(spacing: 8) {
                Image(systemName: item.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(height: 26)
                Text("bm.category.\(item.rawValue)".localized)
                    .font(.system(size: 13, weight: .bold))
                    .tracking(-0.2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(isOn ? BusinessInk.ink : JourneyVisual.primaryText)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 80)
            .background(isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.93, hapticStyle: .light))
        .animation(.easeOut(duration: 0.2), value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("business.category.\(item.rawValue)")
    }

    private var sign: some View {
        VStack(alignment: .leading, spacing: 0) {
            BusinessTitle(text: "bm.reg.sign.title".localized, size: 32).businessRise()
            label("bm.reg.name".localized).padding(.top, 14)
            input("bm.reg.name.hint".localized, text: $page.displayName, field: .name)
                .textInputAutocapitalization(.words)
                .submitLabel(.next)
                .onSubmit { field = .about }
                .onChange(of: page.displayName) { _, text in
                    if text.count > Self.nameLimit { page.displayName = String(text.prefix(Self.nameLimit)) }
                }
            label("bm.reg.about".localized).padding(.top, 16)
            TextField("bm.reg.about.hint".localized, text: $page.description, axis: .vertical)
                .lineLimit(3...6)
                .focused($field, equals: .about)
                .font(.system(size: 17))
                .foregroundStyle(JourneyVisual.primaryText)
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .background(inputBackground)
                .accessibilityIdentifier("business.reg.about")
            Text(aboutLeft > 0 ? BusinessText.plural("bm.reg.about.left", aboutLeft) : "bm.reg.about.enough".localized)
                .font(.system(size: 15))
                .foregroundStyle(aboutLeft > 0 ? JourneyVisual.secondaryText : JourneyVisual.accentText)
                .padding(.top, 8)
            BusinessFlow(spacing: 8) {
                ForEach([("uk", "Українська"), ("de", "Deutsch"), ("en", "English")], id: \.0) { code, title in
                    BusinessChip(title: title, isOn: page.languages.contains(code)) { toggle(code, in: \.languages) }
                }
            }
            .padding(.top, 16)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("bm.reg.languages".localized)
        }
    }

    private var place: some View {
        VStack(alignment: .leading, spacing: 0) {
            BusinessTitle(text: "bm.reg.place.title".localized, size: 32).businessRise()
            BusinessFlow(spacing: 8) {
                ForEach(["onsite", "mobile", "remote"], id: \.self) { mode in
                    BusinessChip(title: "bm.mode.\(mode)".localized, isOn: page.deliveryModes.contains(mode)) { toggle(mode, in: \.deliveryModes) }
                }
            }
            .padding(.top, 14)
            label("bm.reg.address".localized).padding(.top, 14)
            input("bm.reg.address.hint".localized, text: $address, field: .address)
                .textContentType(.fullStreetAddress)
                .submitLabel(.next)
                .onSubmit { field = .person }
            label("bm.reg.person".localized).padding(.top, 14)
            input("bm.reg.person.hint".localized, text: optional(\.representedBy), field: .person)
                .textContentType(.name)
                .textInputAutocapitalization(.words)
                .submitLabel(.next)
                .onSubmit { field = .contact }
            label("bm.reg.contact".localized).padding(.top, 14)
            input("bm.reg.contact.hint".localized, text: $contact, field: .contact)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    // MARK: Pieces

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 16, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText).padding(.bottom, 8)
    }

    private func input(_ placeholder: String, text: Binding<String>, field target: Field) -> some View {
        TextField(placeholder, text: text)
            .focused($field, equals: target)
            .font(.system(size: 17))
            .foregroundStyle(JourneyVisual.primaryText)
            .padding(.horizontal, 16)
            .frame(height: 54)
            .background(inputBackground)
            .accessibilityIdentifier("business.reg.\(target)")
    }

    private var inputBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(JourneyVisual.softSurface)
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
    }

    private func optional(_ path: WritableKeyPath<BusinessProfilePayload, String?>) -> Binding<String> {
        Binding(get: { page[keyPath: path] ?? "" }, set: { page[keyPath: path] = $0.isEmpty ? nil : $0 })
    }

    private func toggle(_ value: String, in path: WritableKeyPath<BusinessProfilePayload, [String]>) {
        if let index = page[keyPath: path].firstIndex(of: value) {
            // One answer always stays chosen.
            if page[keyPath: path].count > 1 { page[keyPath: path].remove(at: index) }
        } else {
            page[keyPath: path].append(value)
        }
    }

    // MARK: Answers

    private var category: BusinessCategory { BusinessCategory(rawValue: page.category) ?? .other }
    private var hasName: Bool { page.displayName.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 }
    private var aboutLeft: Int { max(0, 30 - page.description.trimmingCharacters(in: .whitespacesAndNewlines).count) }
    private var hasPlace: Bool {
        address.trimmingCharacters(in: .whitespaces).count > 4 && (page.representedBy ?? "").trimmingCharacters(in: .whitespaces).count > 4
    }
    private var hasContact: Bool {
        let found = Self.contact(contact)
        return found.phone != nil || found.email != nil
    }
    private var isStepReady: Bool {
        switch step {
        case 2: return hasName && aboutLeft == 0
        case 3: return hasPlace && hasContact
        default: return true
        }
    }

    private func go(to next: Int) {
        field = nil
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { step = max(0, next) }
    }

    private func prefill() {
        if let unfinished = store.unfinishedPage {
            page = unfinished
        } else if let profile = store.profile {
            page = BusinessProfilePayload(profile: profile)
        } else {
            page.category = BusinessCategory.beauty.rawValue
            page.languages = [AppLanguage.current == .de ? "de" : AppLanguage.current == .en ? "en" : "uk"]
            page.deliveryModes = ["onsite"]
            page.serviceArea = [page.subdivisionCode]
        }
        contact = page.phone ?? page.email ?? ""
        address = [page.address, page.city].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        // Someone who has already started does not need the invitation again.
        if step == 0 && (store.unfinishedPage != nil || store.stage == .draft) { step = 1 }
    }

    private func send() {
        field = nil
        isWorking = true
        Task {
            await locate()
            page.canton = page.subdivisionCode
            if await store.savePage(page) {
                store.unfinishedPage = nil
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            isWorking = false
        }
    }

    /// The two one-line answers go into the fields of the page.
    private func gather() {
        let written = Self.split(address.trimmingCharacters(in: .whitespacesAndNewlines))
        page.address = written.street
        page.city = written.city
        let found = Self.contact(contact)
        if let email = found.email {
            page.email = email
            page.phone = nil
        } else if let phone = found.phone {
            page.phone = phone
        }
    }

    /// One line of address becomes street, town, region and a pin. What the map does not know is taken as written.
    private func locate() async {
        gather()
        let line = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let country = ResidenceCountry(rawValue: page.countryCode) ?? .switzerland
        guard let mark = try? await CLGeocoder().geocodeAddressString("\(line), \(country.nativeName)", in: nil, preferredLocale: Locale(identifier: "de_\(country.rawValue)")).first,
              let found = ResidenceCountry(rawValue: mark.isoCountryCode ?? "") else { return }
        page.latitude = mark.location?.coordinate.latitude
        page.longitude = mark.location?.coordinate.longitude
        // "Zürich" stays the way it was written; only a street on its own needs the map to name the town.
        if let city = mark.locality, page.address == nil { page.city = city }
        page.countryCode = found.rawValue
        let areas = CountryCatalog.subdivisions(for: found)
        if let area = areas.first(where: { $0.name == mark.administrativeArea || HolidayCatalog.regionKey($0.code) == mark.administrativeArea }) {
            page.subdivisionCode = area.code
        } else if found != country, let first = areas.first {
            page.subdivisionCode = first.code
        }
        page.serviceArea = [page.subdivisionCode]
    }

    /// A phone number or an e-mail address, whichever was written.
    nonisolated static func contact(_ line: String) -> (phone: String?, email: String?) {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("@") {
            let sides = text.split(separator: "@", omittingEmptySubsequences: false)
            let isEmail = sides.count == 2 && !sides[0].isEmpty && sides[1].contains(".") && !sides[1].hasPrefix(".") && !sides[1].hasSuffix(".") && !text.contains(" ")
            return (nil, isEmail ? text : nil)
        }
        let isPhone = text.filter(\.isNumber).count >= 7 && text.allSatisfy { $0.isNumber || "+-()/. ".contains($0) }
        return (isPhone ? text : nil, nil)
    }

    /// "Bahnhofstrasse 12, 8001 Zürich" → street and town without the postcode.
    nonisolated static func split(_ line: String) -> (street: String?, city: String) {
        let parts = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let last = parts.last else { return (nil, "") }
        let town = last.split(separator: " ").drop { $0.allSatisfy(\.isNumber) }.joined(separator: " ")
        let street = parts.dropLast().joined(separator: ", ")
        return (street.isEmpty ? nil : street, town.isEmpty ? last : town)
    }
}

enum BusinessPalette {
    static let skyTop = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.063, green: 0.078, blue: 0.102, alpha: 1) : UIColor(red: 0.812, green: 0.894, blue: 0.949, alpha: 1) })
    static let skyBottom = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.106, green: 0.137, blue: 0.169, alpha: 1) : UIColor(red: 0.953, green: 0.976, blue: 0.988, alpha: 1) })
}

/// Chips that wrap onto the next line.
struct BusinessFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.maxX).max() ?? 0, height: rows.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, arrange(width: bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var point = CGPoint.zero, rowHeight: CGFloat = 0
        return subviews.map { view in
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if point.x > 0 && point.x + size.width > width {
                point = CGPoint(x: 0, y: point.y + rowHeight + spacing)
                rowHeight = 0
            }
            defer { point.x += size.width + spacing; rowHeight = max(rowHeight, size.height) }
            return CGRect(origin: point, size: size)
        }
    }
}
