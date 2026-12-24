import SwiftUI

/// The words being written. A model of its own, so typing redraws the field and not the whole conversation.
@MainActor
@Observable
final class ChatDraft {
    var text = ""
    var isToolsOpen = false
    /// Goes up each time the field should take the keyboard.
    var focusRequests = 0

    static let limit = 2000
    var canSend: Bool { !text.trimmed.isEmpty && text.count <= Self.limit }

    func suggest(_ words: String) {
        text = words
        isToolsOpen = false
        focusRequests += 1
    }
}

enum ChatTool: String, CaseIterable, Identifiable {
    case time, place, phone
    var id: String { rawValue }
    var title: String { "chat.tool.\(rawValue)".localized }
    var icon: String {
        switch self {
        case .time: "calendar"
        case .place: "mappin.and.ellipse"
        case .phone: "phone.fill"
        }
    }
    var swatch: JourneyCategorySwatch {
        switch self {
        case .time: JourneyCategoryPalette.lime
        case .place: JourneyCategoryPalette.sky
        case .phone: JourneyCategoryPalette.sand
        }
    }
}

struct ChatComposer: View {
    @Bindable var draft: ChatDraft
    let openTool: (ChatTool) -> Void
    let typing: (Bool) -> Void
    let send: () -> Void

    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            if draft.isToolsOpen {
                HStack(spacing: 10) {
                    ForEach(ChatTool.allCases) { tool in
                        Button { openTool(tool) } label: {
                            VStack(spacing: 8) {
                                Image(systemName: tool.icon).font(.system(size: 21, weight: .bold))
                                Text(tool.title).font(.system(size: 14, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .foregroundStyle(tool.swatch.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 82)
                            .background(tool.swatch.fill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
                        .accessibilityIdentifier("chat.tool.\(tool.rawValue)")
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button { draft.isToolsOpen.toggle() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .rotationEffect(.degrees(draft.isToolsOpen ? 45 : 0))
                        .frame(width: 46, height: 46)
                        .background(JourneyVisual.softSurface, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
                .accessibilityLabel((draft.isToolsOpen ? "common.close" : "chat.tools").localized)
                .accessibilityIdentifier("chat.tools")

                TextField("chat.composer.placeholder".localized, text: $draft.text, axis: .vertical)
                    .font(.system(size: 17))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .lineLimit(1...6)
                    .focused($isFocused)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minHeight: 46)
                    .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if draft.text.count > ChatDraft.limit - 200 {
                            Text("\(ChatDraft.limit - draft.text.count)")
                                .font(.system(size: 12, weight: .bold)).monospacedDigit()
                                .foregroundStyle(draft.text.count > ChatDraft.limit ? JourneyVisual.coral : JourneyVisual.secondaryText)
                                .offset(x: -14, y: -16)
                        }
                    }
                    .onChange(of: draft.text) { _, text in typing(!text.isEmpty) }
                    .accessibilityIdentifier("chat.field")

                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 19, weight: .black))
                        .foregroundStyle(draft.canSend ? BusinessInk.ink : JourneyVisual.secondaryText)
                        .frame(width: 46, height: 46)
                        .background(draft.canSend ? JourneyVisual.lime : JourneyVisual.softSurface, in: Circle())
                        .scaleEffect(draft.canSend || reduceMotion ? 1 : 0.88)
                        .contentShape(Circle())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.88, hapticStyle: .medium))
                .disabled(!draft.canSend)
                .accessibilityLabel("a11y.send".localized)
                .accessibilityIdentifier("chat.send")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(JourneyVisual.softBorder).frame(height: 1) }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78), value: draft.canSend)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: draft.isToolsOpen)
        .onChange(of: draft.focusRequests) { isFocused = true }
        .onChange(of: isFocused) { _, focused in if focused { draft.isToolsOpen = false } }
        .onChange(of: draft.isToolsOpen) { _, open in if open { isFocused = false } }
    }
}

/// A form for one card: a time, an address or a number.
struct ChatToolSheet: View {
    let tool: ChatTool
    let store: ChatStore
    let send: (ChatCard) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Text("chat.tool.\(tool.rawValue).title".localized)
                    .font(Editorial.display(26))
                    .textCase(.uppercase)
                    .tracking(-0.6)
                    .foregroundStyle(JourneyVisual.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Button { dismiss() } label: { ChatRoundIcon(icon: "xmark") }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
                    .accessibilityLabel("common.close".localized)
                    .accessibilityIdentifier("chat.tool.close")
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 16)
            switch tool {
            case .time: ChatTimeForm(finish: finish)
            case .place: ChatPlaceForm(known: store.lastCard { if case .place = $0 { true } else { false } }, finish: finish)
            case .phone: ChatPhoneForm(known: store.lastCard { if case .phone = $0 { true } else { false } }, finish: finish)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .presentationDetents([.height(tool == .time ? 440 : 380), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(30)
    }

    private func finish(_ card: ChatCard) {
        send(card)
        dismiss()
    }
}

private struct ChatTimeForm: View {
    let finish: (ChatCard) -> Void

    @State private var day: Date
    @State private var hour: Int
    @State private var minute = 0

    init(finish: @escaping (ChatCard) -> Void) {
        self.finish = finish
        // The next full hour but one, or tomorrow afternoon once the day is nearly over.
        let today = ChatCard.calendar.startOfDay(for: Date())
        let now = ChatCard.calendar.component(.hour, from: Date())
        let isLate = now >= 19
        _day = State(initialValue: isLate ? ChatCard.calendar.date(byAdding: .day, value: 1, to: today) ?? today : today)
        _hour = State(initialValue: isLate ? 14 : min(22, max(9, now + 2)))
    }

    private var days: [Date] {
        let today = ChatCard.calendar.startOfDay(for: Date())
        return (0..<28).compactMap { ChatCard.calendar.date(byAdding: .day, value: $0, to: today) }
    }

    private var date: Date { ChatCard.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(days, id: \.self) { item in
                        tile(isOn: item == day, width: 62, height: 78) { day = item } label: {
                            VStack(spacing: 1) {
                                Text(ChatText.meetingShortWeekday(item)).font(.system(size: 14))
                                Text(ChatText.meetingDay(item)).font(.system(size: 28, weight: .black)).tracking(-0.8)
                            }
                        }
                        .accessibilityLabel("\(ChatText.meetingWeekday(item)), \(ChatText.day(item))")
                    }
                }
                .padding(.horizontal, 20)
            }
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(7..<23, id: \.self) { item in
                            tile(isOn: item == hour, width: 54, height: 50) { hour = item } label: {
                                Text("\(item)").font(.system(size: 20, weight: .black)).monospacedDigit()
                            }
                            .id(item)
                            .accessibilityLabel("\(item):00")
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .onAppear { scroll.scrollTo(hour, anchor: .center) }
            }
            HStack(spacing: 8) {
                ForEach([0, 15, 30, 45], id: \.self) { item in
                    tile(isOn: item == minute, width: nil, height: 46) { minute = item } label: {
                        Text(String(format: ":%02d", item)).font(.system(size: 18, weight: .heavy)).monospacedDigit()
                    }
                }
            }
            .padding(.horizontal, 20)
            BusinessPrimaryButton(title: ChatText.meeting(date), icon: "arrow.up", isEnabled: date > Date()) { finish(.time(date)) }
                .accessibilityIdentifier("chat.tool.send")
                .padding(.horizontal, 20)
                .padding(.top, 4)
        }
    }

    private func tile(isOn: Bool, width: CGFloat?, height: CGFloat, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) {
            label()
                .foregroundStyle(isOn ? BusinessInk.ink : JourneyVisual.primaryText)
                .frame(maxWidth: width == nil ? .infinity : nil)
                .frame(width: width, height: height)
                .background(isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        .animation(.easeOut(duration: 0.16), value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ChatPlaceForm: View {
    let known: ChatCard?
    let finish: (ChatCard) -> Void

    private enum Field { case postcode, town, street }
    @State private var address = PostalAddress()
    @State private var foundTown = ""
    @FocusState private var field: Field?

    private var country: ResidenceCountry { ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland }
    private var isReady: Bool { address.missing(in: country, needsStreet: true) == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                input("bm.reg.postcode", $address.postcode, .postcode).keyboardType(.numberPad).textContentType(.postalCode).frame(width: 116)
                input("bm.reg.town", $address.town, .town).textContentType(.addressCity).submitLabel(.next).onSubmit { field = .street }
            }
            input("bm.reg.street", $address.street, .street).textContentType(.streetAddressLine1).submitLabel(.done)
            Text("chat.tool.private".localized).font(.system(size: 14)).foregroundStyle(JourneyVisual.secondaryText).padding(.top, 4)
            BusinessPrimaryButton(title: "chat.tool.place.send".localized, icon: "arrow.up", isEnabled: isReady) {
                if let line = address.line { finish(.place(line)) }
            }
            .accessibilityIdentifier("chat.tool.send")
            .padding(.top, 8)
        }
        .padding(.horizontal, 20)
        .onAppear {
            if case .place(let line) = known { address = PostalAddress(line: line, town: "") }
            foundTown = address.town
            if address.street.isEmpty { field = .postcode }
        }
        .onChange(of: address.postcode) { _, text in
            let clean = PostalAddress.postcode(text, in: country)
            if clean != text { address.postcode = clean }
            if clean.count == PostalAddress.postcodeLength(in: country), field == .postcode { field = .town }
        }
        .task(id: address.postcode) {
            // A town typed by hand is never replaced.
            guard address.postcode.count == PostalAddress.postcodeLength(in: country), address.town.isEmpty || address.town == foundTown else { return }
            let asked = address.postcode
            guard let town = await TownFinder.town(postcode: asked, in: country), !Task.isCancelled, address.postcode == asked,
                  address.town.isEmpty || address.town == foundTown else { return }
            foundTown = town
            address.town = town
            if field == .town { field = .street }
        }
    }

    private func input(_ key: String, _ text: Binding<String>, _ target: Field) -> some View {
        TextField(key.localized, text: text)
            .focused($field, equals: target)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.words)
            .chatInput()
            .accessibilityIdentifier("chat.place.\(target)")
    }
}

private struct ChatPhoneForm: View {
    let known: ChatCard?
    let finish: (ChatCard) -> Void

    @State private var phone = PhoneNumber(nil, home: APIClient.countryCode)
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                DialCodeButton(country: $phone.country)
                TextField(phone.country.sample.isEmpty ? "bm.reg.number".localized : phone.country.sample, text: Binding(
                    get: { phone.national }, set: { if $0 != phone.national { phone.enter($0) } }
                ))
                .focused($isFocused)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .chatInput()
                .accessibilityIdentifier("chat.phone.number")
            }
            PhoneDigitsHint(phone: phone, isTyping: true)
            Text("chat.tool.private".localized).font(.system(size: 14)).foregroundStyle(JourneyVisual.secondaryText).padding(.top, 4)
            BusinessPrimaryButton(title: "chat.tool.phone.send".localized, icon: "arrow.up", isEnabled: phone.isValid) {
                if let line = phone.line { finish(.phone(line)) }
            }
            .accessibilityIdentifier("chat.tool.send")
            .padding(.top, 8)
        }
        .padding(.horizontal, 20)
        .onAppear {
            if case .phone(let number) = known { phone = PhoneNumber(number, home: APIClient.countryCode) }
            isFocused = phone.isEmpty
        }
    }
}

private extension View {
    func chatInput() -> some View {
        font(.system(size: 17))
            .foregroundStyle(JourneyVisual.primaryText)
            .padding(.horizontal, 16)
            .frame(height: 54)
            .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
    }
}
