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
    @State private var address = PostalAddress()
    /// The town the map found for the postcode; only what nobody typed may be replaced.
    @State private var foundTown = ""
    @State private var phone = PhoneNumber(nil, home: APIClient.countryCode)
    @State private var email = ""
    @State private var prefersEmail = false
    @State private var isWorking = false
    @State private var showsInside = false
    @FocusState private var field: Field?
    @State private var visibleHeight = 0

    private enum Field { case name, about, postcode, town, street, person, phone, email }

    private static let categories: [BusinessCategory] = [
        .beauty, .food, .health, .legal, .translation, .finance, .education, .it,
        .repair, .cleaning, .moving, .auto, .retail, .events, .community, .other
    ]
    static let nameLimit = 26

    var body: some View {
        ZStack {
            if step == 0 {
                BusinessWelcome(startsDark: startsDark) { go(to: 1) }.transition(.opacity)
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

    // MARK: Steps

    private var steps: some View {
        VStack(spacing: 0) {
            header
            shopCard
            ScrollViewReader { scroll in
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
                .onGeometryChange(for: Int.self) { Int($0.size.height) } action: { visibleHeight = $0 }
                // The button below covers what the keyboard alone would leave visible, and the keyboard may come late.
                .task(id: "\(String(describing: field))\(phone.isEmpty || phone.isValid)\(visibleHeight)") {
                    guard let field else { return }
                    // Once more after the system has done its own, shorter scroll.
                    for pause in [250, 450] {
                        try? await Task.sleep(for: .milliseconds(pause))
                        guard !Task.isCancelled else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { scroll.scrollTo(field == .phone ? "block.phone" : "field.\(field)", anchor: field == .phone ? .bottom : .center) }
                    }
                }
            }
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
                    address: step == 3 ? address.street : nil,
                    lights: BusinessShopLights(sign: hasName, windows: showsInside || (hasPlace && step == 3)),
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
        .task(id: "\(step) \(page.category)") {
            // A freshly picked trade switches its windows on for a moment, so one can look inside.
            guard step == 1 else { return showsInside = false }
            showsInside = true
            guard (try? await Task.sleep(for: .seconds(2.4))) != nil else { return }
            showsInside = false
        }
    }

    /// While something is missing the button names it and leads there.
    private var footer: some View {
        let missing = missing
        return BusinessPrimaryButton(
            title: missing.map { "posting.next".localized(with: "bm.reg.missing.\($0)".localized) } ?? (step == 3 ? "bm.reg.send" : "bm.reg.next").localized,
            trailingIcon: missing != nil ? "arrow.down" : step == 3 ? nil : "arrow.right",
            isBusy: isWorking
        ) {
            if let missing { field = missing } else if step == 3 { send() } else { go(to: step + 1) }
        }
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
            HStack {
                label("bm.reg.address".localized)
                Spacer(minLength: 8)
                countryMenu
            }
            .padding(.top, 14)
            HStack(spacing: 8) {
                input("bm.reg.postcode".localized, text: $address.postcode, field: .postcode)
                    .keyboardType(.numberPad)
                    .textContentType(.postalCode)
                    .frame(width: 116)
                input("bm.reg.town".localized, text: $address.town, field: .town)
                    .textContentType(.addressCity)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .onSubmit { field = .street }
            }
            .onChange(of: address.postcode) { _, text in
                let clean = PostalAddress.postcode(text, in: country)
                if clean != text { address.postcode = clean }
                if clean.count == PostalAddress.postcodeLength(in: country), field == .postcode { field = .town }
            }
            .task(id: "\(address.postcode)\(country.rawValue)") { await findTown() }
            input((needsStreet ? "bm.reg.street" : "bm.reg.street.optional").localized, text: $address.street, field: .street)
                .textContentType(.streetAddressLine1)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .onSubmit { field = .person }
                .padding(.top, 8)
            label("bm.reg.person".localized).padding(.top, 16)
            input("bm.reg.person.hint".localized, text: optional(\.representedBy), field: .person)
                .textContentType(.name)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .onSubmit { field = prefersEmail ? .email : .phone }
            HStack {
                label("bm.reg.contact".localized)
                Spacer(minLength: 8)
                sideButton((prefersEmail ? "bm.reg.use_phone" : "bm.reg.use_email").localized, icon: prefersEmail ? "phone.fill" : "envelope.fill")
            }
            .padding(.top, 16)
            if prefersEmail {
                input("name@example.com", text: $email, field: .email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        DialCodeButton(country: $phone.country)
                        input(phone.country.sample.isEmpty ? "bm.reg.number".localized : phone.country.sample, text: number, field: .phone)
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                    }
                    PhoneDigitsHint(phone: phone, isTyping: field == .phone)
                }
                .padding(.bottom, 12)
                .id("block.phone")
            }
        }
        .onChange(of: field) { old, _ in if old == .phone { phone.tidy() } }
    }

    private var number: Binding<String> {
        Binding(get: { phone.national }, set: { if $0 != phone.national { phone.enter($0) } })
    }

    private var countryMenu: some View {
        Menu {
            Picker("bm.reg.country".localized, selection: Binding(get: { country }, set: choose)) {
                ForEach(ResidenceCountry.allCases) { Text("\($0.flag) \($0.name)").tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Text("\(country.flag) \(country.name)")
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(JourneyVisual.secondaryText)
            .padding(.bottom, 8)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("business.reg.country")
    }

    private func sideButton(_ title: String, icon: String) -> some View {
        Button {
            prefersEmail.toggle()
            field = prefersEmail ? .email : .phone
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(JourneyVisual.secondaryText)
                .padding(.bottom, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("business.reg.contact_kind")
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
            .id("field.\(target)")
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
    private var country: ResidenceCountry { ResidenceCountry(rawValue: page.countryCode) ?? .switzerland }
    /// Customers who come by need the door; a town is enough for work on site or online.
    private var needsStreet: Bool { page.deliveryModes.contains("onsite") }
    private var hasPlace: Bool { address.missing(in: country, needsStreet: needsStreet) == nil }
    /// The Impressum needs the first and the last name.
    private var hasPerson: Bool { (page.representedBy ?? "").split(separator: " ").filter { $0.count > 1 }.count > 1 }

    /// The first open question of the step.
    private var missing: Field? {
        switch step {
        case 2: return !hasName ? .name : aboutLeft > 0 ? .about : nil
        case 3:
            switch address.missing(in: country, needsStreet: needsStreet) {
            case .postcode: return .postcode
            case .town: return .town
            case .street: return .street
            case nil: break
            }
            if !hasPerson { return .person }
            return prefersEmail ? (Self.isEmail(email) ? nil : .email) : (phone.isValid ? nil : .phone)
        default: return nil
        }
    }

    private func choose(_ next: ResidenceCountry) {
        guard next != country else { return }
        page.countryCode = next.rawValue
        if let first = CountryCatalog.subdivisions(for: next).first { page.subdivisionCode = first.code }
        address.postcode = ""
        if address.town == foundTown { address.town = "" }
        if phone.isEmpty, let dial = DialCountry.find(next.rawValue) { phone.country = dial }
        field = .postcode
    }

    /// The postcode is enough to know the town; what somebody typed stays.
    private func findTown() async {
        guard address.postcode.count == PostalAddress.postcodeLength(in: country), address.town.trimmed.isEmpty || address.town == foundTown else { return }
        guard let town = await TownFinder.town(postcode: address.postcode, in: country), !Task.isCancelled,
              address.town.trimmed.isEmpty || address.town == foundTown else { return }
        foundTown = town
        address.town = town
        if field == .town { field = .street }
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
        address = PostalAddress(line: page.address, town: page.city)
        phone = PhoneNumber(page.phone, home: page.countryCode)
        email = page.email ?? ""
        prefersEmail = phone.isEmpty && !email.isEmpty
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

    /// The answers in parts go into the fields of the page.
    private func gather() {
        let before = page.address
        page.address = address.line
        page.city = address.town.trimmed
        if page.address != before {
            page.latitude = nil
            page.longitude = nil
        }
        phone.tidy()
        page.phone = phone.line
        page.email = email.trimmed.isEmpty ? nil : email.trimmed
    }

    /// The region and the pin for the map. What the map does not know is taken as written.
    private func locate() async {
        gather()
        // Half a number or half an e-mail left behind the other answer is not sent.
        if !phone.isValid { page.phone = nil }
        if !Self.isEmail(email) { page.email = nil }
        let country = country
        let line = [address.street.trimmed, "\(address.postcode) \(address.town.trimmed)", country.nativeName].filter { !$0.isEmpty }.joined(separator: ", ")
        if let mark = try? await CLGeocoder().geocodeAddressString(line, in: nil, preferredLocale: Locale(identifier: "de_\(country.rawValue)")).first,
           mark.isoCountryCode == country.rawValue {
            page.latitude = mark.location?.coordinate.latitude
            page.longitude = mark.location?.coordinate.longitude
            if let area = CountryCatalog.subdivisions(for: country).first(where: { $0.name == mark.administrativeArea || HolidayCatalog.regionKey($0.code) == mark.administrativeArea }) {
                page.subdivisionCode = area.code
            }
        }
        page.serviceArea = [page.subdivisionCode]
    }

    nonisolated static func isEmail(_ line: String) -> Bool {
        let text = line.trimmed
        let sides = text.split(separator: "@", omittingEmptySubsequences: false)
        return sides.count == 2 && !sides[0].isEmpty && sides[1].contains(".") && !sides[1].hasPrefix(".") && !sides[1].hasSuffix(".") && !text.contains(" ")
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

// MARK: - Invitation

/// The street at night with a shop that could be yours. A guest is asked for an account first: the page, the customers
/// and the bookings have to belong to somebody.
struct BusinessWelcome: View {
    var isGuest = false
    let startsDark: Bool
    let start: () -> Void
    var signIn: () -> Void = {}

    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.businessScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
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
                    BusinessHeading(
                        first: (isGuest ? "bm.guest.title1" : "bm.welcome.title1").localized,
                        marked: (isGuest ? "bm.guest.title2" : "bm.welcome.title2").localized, size: 35
                    )
                    HStack(alignment: .top, spacing: 10) {
                        promise("storefront", JourneyCategoryPalette.lime, "bm.welcome.page")
                        promise("mappin.and.ellipse", JourneyCategoryPalette.sky, "bm.welcome.map")
                        promise("calendar", JourneyCategoryPalette.teal, "bm.welcome.booking")
                    }
                    .padding(.top, 30)
                    .businessRise(3)
                    Spacer(minLength: 16)
                    if isGuest {
                        BusinessPrimaryButton(title: "bm.guest.register".localized, trailingIcon: "arrow.right", hasSnow: true, action: start)
                            .accessibilityIdentifier("business.guest.register")
                        Button("bm.guest.sign_in".localized, action: signIn)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .contentShape(Rectangle())
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("business.guest.sign_in")
                    } else {
                        Text("bm.welcome.free".localized)
                            .font(.system(size: 15))
                            .foregroundStyle(BusinessInk.onCard)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 16)
                        BusinessPrimaryButton(title: "bm.welcome.start".localized, trailingIcon: "arrow.right", hasSnow: true, action: start)
                            .accessibilityIdentifier("business.welcome.start")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, isGuest ? 4 : 12)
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
}

/// The business side without an account. Signing in leads on from here, not back to the usual app.
struct BusinessGuestPage: View {
    private enum Sheet: String, Identifiable {
        case entry, login
        var id: String { rawValue }
    }

    @EnvironmentObject private var store: BusinessModeStore
    @State private var startsDark = false
    @State private var sheet: Sheet?

    var body: some View {
        BusinessWelcome(isGuest: true, startsDark: startsDark) { sheet = .entry } signIn: { sheet = .login }
            .onAppear { startsDark = store.wipe == nil }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .entry: AuthEntryView(showsCloseButton: true) { self.sheet = nil }
                case .login: LoginView(onRequestRegistration: { self.sheet = .entry })
                }
            }
    }
}
