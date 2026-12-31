import SwiftUI

struct CreateListingView: View {
    var listingType: ListingType = .service
    var onCreated: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var title = ""
    @State private var description = ""
    /// No default: a preselected "Other" sent most listings into a category nobody browses.
    @State private var category: ServiceCategory?
    @State private var itemCategory: ItemCategory?
    @State private var canton = APIClient.subdivisionCode
    @State private var priceInfo = ""
    @State private var priceText = ""
    @State private var isFreeItem = false
    @State private var condition: ItemCondition? = .used
    @State private var negotiable = false
    @State private var contactType: ContactType = .telegram
    @State private var contactValue = ""
    @State private var authorName = ""

    @State private var isSubmitting = false
    @State private var showSuccess = false
    @State private var showMyListings = false
    @State private var showCantonPicker = false
    @State private var errorMessage: String?
    @State private var showPlusPaywall = false
    @State private var photos: [ListingPhoto] = []
    @State private var draftStore: PostingDraftStore<ListingForm>?
    @State private var isContinued = false

    @State private var suggestedCategory: ServiceCategory?
    @State private var categorySuggestionVisible = false

    @FocusState private var focusedField: FormField?

    private enum FormField: Hashable {
        case title, description, price, contact, author
    }

    private var isItem: Bool { listingType == .item }

    private var isValid: Bool { requiredSteps.allSatisfy { $0 } }

    private var parsedPrice: Int? {
        guard let value = Int(priceText.trimmingCharacters(in: .whitespaces)), value >= 0 else { return nil }
        return value
    }

    private var currencyCode: String { APIClient.countryCode == "CH" ? "CHF" : "EUR" }
    private var country: ResidenceCountry { ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland }

    private var hasTitle: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }
    private var hasDescription: Bool { (description.nilIfBlank?.count ?? 0) >= ListingDraft.shortestAbout }
    private var hasAbout: Bool { hasTitle && hasDescription }
    private var hasPrice: Bool { !isItem || isFreeItem || parsedPrice != nil }
    /// The contact in a form that opens for everybody.
    private var contact: String? { ContactLink.tidy(contactValue, type: contactType, country: APIClient.countryCode) }
    private var hasContact: Bool { contact != nil && !authorName.trimmingCharacters(in: .whitespaces).isEmpty }
    private var hasCategory: Bool { isItem ? itemCategory != nil : category != nil }

    /// Steps that gate publishing; a service price stays optional, so it is not one of them.
    private var requiredSteps: [Bool] {
        isItem ? [hasAbout, hasCategory, hasPrice, hasContact] : [hasAbout, hasCategory, hasContact]
    }

    private var stepsLeft: Int { requiredSteps.filter { !$0 }.count }

    private var missingHint: String {
        var missing: [String] = []
        if !hasTitle { missing.append("marketplace.field.title".localized) }
        if !hasDescription { missing.append(descriptionLabel) }
        if !hasCategory { missing.append("marketplace.field.category".localized) }
        if !hasPrice { missing.append("marketplace.field.price".localized) }
        if contact == nil { missing.append("marketplace.field.contact".localized) }
        if authorName.trimmingCharacters(in: .whitespaces).isEmpty { missing.append("marketplace.field.author".localized) }
        return "marketplace.create.missing".localized(with: missing.joined(separator: ", ").lowercased())
    }

    private var descriptionLabel: String {
        (isItem ? "marketplace.field.item_description" : "marketplace.field.description").localized
    }

    private var previewPrice: String {
        if isItem {
            if isFreeItem { return "marketplace.free".localized }
            if let parsedPrice { return "\(currencyCode) \(parsedPrice)" }
            return "marketplace.create.price_needed".localized
        }
        let trimmed = priceInfo.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "marketplace.create.price_on_request".localized : trimmed
    }

    private var previewCategory: (title: String, icon: String, swatch: JourneyCategorySwatch)? {
        if isItem { return itemCategory.map { ($0.displayName, $0.icon, $0.swatch) } }
        return category.map { ($0.displayName, $0.icon, $0.swatch) }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                JourneyPageBackground(isCalm: true)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        header
                        if isContinued {
                            PostingDraftNote {
                                focusedField = nil
                                draftStore?.remove()
                                withAnimation(.easeOut(duration: 0.2)) {
                                    fill(ListingForm(), photos: [])
                                    isContinued = false
                                }
                            }
                        }
                        previewCard
                        PostingSection("marketplace.field.photos".localized, done: !photos.isEmpty, optional: true, boxed: false) {
                            ListingPhotosRow(photos: $photos)
                        }
                        PostingSection((isItem ? "marketplace.step.about_item" : "marketplace.step.about").localized, done: hasAbout) {
                            aboutContent
                        }
                        PostingSection("marketplace.field.category".localized, done: hasCategory, boxed: false) {
                            categoryChips
                        }
                        PostingSection("marketplace.field.price".localized, done: isItem ? hasPrice : !priceInfo.isEmpty, optional: !isItem) {
                            if isItem {
                                ItemPriceRows(
                                    currency: currencyCode, isFree: $isFreeItem, amount: $priceText, negotiable: $negotiable,
                                    condition: $condition, focused: $focusedField, field: .price
                                )
                            } else {
                                ServicePriceRow(text: $priceInfo, focused: $focusedField, field: .price)
                            }
                        }
                        PostingSection("marketplace.create.where_contact".localized, done: hasContact) {
                            contactContent
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
                .scrollDismissesKeyboard(.interactively)
                .clearsTheClock()
                // Part of the safe area, so the field being typed in stops above the bar, not behind it.
                .safeAreaInset(edge: .bottom, spacing: PostingBarBackground.fade) { publishBar }
            }
            .toolbar(.hidden, for: .navigationBar)
            // However the thank-you sheet goes away, the form goes with it: the listing is sent already.
            .sheet(isPresented: $showSuccess, onDismiss: { dismiss() }) { successSheet }
            .sheet(isPresented: $showMyListings) { MyListingsView(onCreate: { showMyListings = false }) }
            .fullScreenCover(isPresented: $showPlusPaywall) { SubscriptionView(source: .marketplace) }
            .sheet(isPresented: $showCantonPicker) {
                CantonPickerSheet(selectedCanton: $canton, country: country)
            }
            .alert("marketplace.error_title".localized, isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("common.ok".localized) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .onAppear(perform: restoreDraft)
        .keepsDraft(form, photos: photos, in: draftStore)
        .onChange(of: focusedField) { old, _ in
            if old == .contact, let contact { contactValue = contact }
        }
    }

    // MARK: - Draft

    private var form: ListingForm {
        ListingForm(
            photos: photos.map { ListingForm.Photo(id: $0.id, path: $0.path) },
            title: title, about: description, category: category, itemCategory: itemCategory, region: canton,
            priceInfo: priceInfo, amount: priceText, isFree: isFreeItem, condition: condition, negotiable: negotiable,
            contactType: contactType, contactValue: contactValue, authorName: authorName
        )
    }

    private func fill(_ form: ListingForm, photos: [ListingPhoto]) {
        self.photos = photos
        title = form.title
        description = form.about
        category = form.category
        itemCategory = form.itemCategory
        canton = form.region
        priceInfo = form.priceInfo
        priceText = form.amount
        isFreeItem = form.isFree
        condition = form.condition
        negotiable = form.negotiable
        contactType = form.contactType
        contactValue = form.contactValue
        authorName = form.authorName
    }

    /// Runs again when a sheet over the form closes, so only the first time counts.
    private func restoreDraft() {
        guard draftStore == nil else { return }
        let store = PostingDraftStore<ListingForm>(kind: listingType.rawValue)
        draftStore = store
        guard let (saved, isSameCountry) = store.read() else { return }
        var form = saved
        if !isSameCountry { form.region = APIClient.subdivisionCode }
        fill(form, photos: form.photos.compactMap { store.photo(id: $0.id, path: $0.path) })
        isContinued = true
    }

    // MARK: - Header & preview

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                PostingCircleButton("xmark", label: "common.cancel".localized) { dismiss() }
                Spacer(minLength: 8)
                Text((isItem ? "marketplace.create_item_title" : "marketplace.create_title").localized)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                PostingCircleButton("list.bullet", label: "marketplace.my_listings".localized) { showMyListings = true }
            }

            HStack(spacing: 4) {
                ForEach(Array(requiredSteps.enumerated()), id: \.offset) { _, done in
                    Capsule()
                        .fill(done ? JourneyVisual.lime : JourneyVisual.primaryText.opacity(0.1))
                        .frame(height: 4)
                }
            }
            .animation(.easeOut(duration: 0.25), value: requiredSteps)

            Text(isValid ? "marketplace.create.ready".localized : "marketplace.create.steps_left".localized(with: stepsLeft))
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isValid ? JourneyVisual.accentText : JourneyVisual.secondaryText)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: stepsLeft)
        }
        .padding(.top, 6)
    }

    /// How the listing will look in the feed, updated while the form is filled.
    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            PostingLabel("marketplace.create.preview".localized)
            HStack(spacing: 12) {
                previewThumb
                VStack(alignment: .leading, spacing: 5) {
                    Text(previewCategory?.title ?? "marketplace.create.pick_category".localized)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(previewCategory?.swatch.ink ?? JourneyVisual.secondaryText)
                        .lineLimit(1)
                    Text(title.isEmpty ? "marketplace.create.preview_title".localized : title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(title.isEmpty ? JourneyVisual.secondaryText : JourneyVisual.primaryText)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        Text(previewPrice)
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundColor(hasPrice ? .black : JourneyVisual.secondaryText)
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background(hasPrice ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
                        Label(canton == "all" ? country.flag : canton, systemImage: "mappin")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(JourneyVisual.secondaryText)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.softBorder))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.05), radius: 12, y: 4)
        }
        .animation(.easeOut(duration: 0.2), value: title)
        .animation(.easeOut(duration: 0.2), value: photos)
    }

    @ViewBuilder
    private var previewThumb: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            if let image = photos.first?.picked?.image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let cat = previewCategory {
                cat.swatch.fill
                Image(systemName: cat.icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(cat.swatch.ink)
            } else {
                JourneyVisual.softSurface
                Image(systemName: "photo")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText.opacity(0.6))
            }
        }
        .frame(width: 72, height: 72)
        .cropped(to: shape)
    }

    // MARK: - About

    private var aboutContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                TextField((isItem ? "marketplace.field.item_title_placeholder" : "marketplace.field.title_placeholder").localized, text: $title)
                    .focused($focusedField, equals: .title)
                    .font(.system(size: 16, weight: .semibold))
                    .onChange(of: title) { _, newValue in
                        if newValue.count > 100 { title = String(newValue.prefix(100)) }
                        updateCategorySuggestion(for: newValue)
                    }
                if title.count > 80 {
                    Text("\(title.count)/100")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(title.count > 95 ? Theme.Colors.error : JourneyVisual.secondaryText)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 50)

            PostingDivider()

            PostingAboutEditor(
                prompt: (isItem ? "marketplace.field.item_description_placeholder" : "marketplace.field.description_placeholder").localized,
                text: $description,
                shortest: ListingDraft.shortestAbout,
                limit: ListingDraft.Limit.about,
                focused: $focusedField,
                field: .description,
                identifier: "marketplace.create.about"
            )
        }
    }

    // MARK: - Category

    private var categoryChips: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let suggested = suggestedCategory, categorySuggestionVisible, suggested != category {
                suggestedCategoryBadge(suggested)
                    .transition(.scale(scale: 0.85, anchor: .leading).combined(with: .opacity))
            }
            FlowLayout(spacing: 8) {
                if isItem {
                    ForEach(ItemCategory.allCases) { cat in
                        PostingCategoryChip(title: cat.displayName, icon: cat.icon, swatch: cat.swatch, selected: itemCategory == cat, suggested: false) {
                            itemCategory = cat
                            if cat == .free { isFreeItem = true }
                        }
                    }
                } else {
                    ForEach(ServiceCategory.allCases) { cat in
                        PostingCategoryChip(
                            title: cat.displayName, icon: cat.icon, swatch: cat.swatch, selected: category == cat,
                            suggested: suggestedCategory == cat && categorySuggestionVisible && category != cat
                        ) {
                            category = cat
                            if suggestedCategory == cat { categorySuggestionVisible = false }
                        }
                    }
                }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: categorySuggestionVisible)
    }

    // MARK: - Location & contact

    private var contactContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            PostingRegionRow(icon: "mappin.and.ellipse", country: country, code: canton) { showCantonPicker = true }

            PostingDivider()

            PostingSegmentTrack {
                ForEach(ContactType.userSelectable) { type in
                    PostingSegment(type.displayName, icon: type.icon, selected: contactType == type) { contactType = type }
                }
            }
            .padding(10)

            HStack(spacing: 10) {
                Image(systemName: contactType.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(JourneyVisual.accentStrong)
                    .frame(width: 20)
                TextField(contactType.placeholder, text: $contactValue)
                    .focused($focusedField, equals: .contact)
                    .font(.system(size: 16, weight: .medium))
                    .keyboardType(contactType == .email ? .emailAddress : contactType == .telegram ? .default : .phonePad)
                    .textContentType(contactType == .email ? .emailAddress : contactType == .phone ? .telephoneNumber : nil)
                    .textInputAutocapitalization(.never)
            }
            .padding(.horizontal, 14)
            .frame(height: 50)

            if contact == nil, !contactValue.trimmed.isEmpty, focusedField != .contact { ContactHint(type: contactType) }

            PostingDivider()

            HStack(spacing: 10) {
                Text(authorName.isEmpty ? "?" : String(authorName.prefix(1)).uppercased())
                    .font(.system(size: 11, weight: .black))
                    .foregroundColor(.black)
                    .frame(width: 22, height: 22)
                    .background(JourneyVisual.lime, in: Circle())
                TextField("marketplace.field.author_placeholder".localized, text: $authorName)
                    .focused($focusedField, equals: .author)
                    .font(.system(size: 16, weight: .medium))
                    .textContentType(.name)
            }
            .padding(.horizontal, 13)
            .frame(height: 50)
        }
    }

    // MARK: - Publish

    private var publishBar: some View {
        VStack(spacing: 8) {
            if !isValid {
                Text(missingHint)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .transition(.opacity)
            }
            Button {
                focusedField = nil
                Task { await submit() }
            } label: {
                HStack(spacing: 10) {
                    if isSubmitting {
                        ProgressView().tint(.black)
                        Text(photos.isEmpty ? "marketplace.submit".localized : "marketplace.photos_uploading".localized)
                    } else {
                        Text("marketplace.submit".localized)
                        Image(systemName: "arrow.right")
                    }
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(isValid ? .black : JourneyVisual.secondaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(isValid ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
                .shadow(color: isValid ? JourneyVisual.lime.opacity(0.35) : .clear, radius: 14, y: 6)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
            .disabled(!isValid || isSubmitting)
            .accessibilityIdentifier("marketplace.create.submit")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(alignment: .top) { PostingBarBackground() }
        .animation(.easeOut(duration: 0.2), value: isValid)
    }

    // MARK: - Success Sheet

    private var successSheet: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark")
                .font(.system(size: 34, weight: .black))
                .foregroundColor(.black)
                .frame(width: 88, height: 88)
                .background(JourneyVisual.lime, in: Circle())
                .shadow(color: JourneyVisual.lime.opacity(0.45), radius: 20, y: 8)
            Text("marketplace.success_title".localized)
                .font(.title2.bold())
                .foregroundColor(JourneyVisual.primaryText)
            Text("marketplace.success_subtitle".localized)
                .font(.subheadline)
                .foregroundColor(JourneyVisual.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
            Button { showSuccess = false } label: {
                Text("common.ok".localized)
                    .font(.headline)
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(JourneyVisual.lime, in: Capsule())
                    .festiveSnow(cornerRadius: 27)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity)
        .background(JourneyVisual.pageBackground)
        .presentationDetents([.medium])
    }

    // MARK: - Shared Components

    private func suggestedCategoryBadge(_ cat: ServiceCategory) -> some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                category = cat
                categorySuggestionVisible = false
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkle").font(.system(size: 9, weight: .bold))
                Text("marketplace.create.suggested".localized(with: cat.displayName))
                    .font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(JourneyVisual.lime.opacity(0.35), in: Capsule())
            .foregroundColor(JourneyVisual.primaryText)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Auto-Suggest Category

    private func updateCategorySuggestion(for text: String) {
        guard listingType == .service else { return }
        let lower = text.lowercased()
        guard lower.count >= 3 else {
            withAnimation { categorySuggestionVisible = false }
            return
        }

        let mapping: [(keywords: [String], category: ServiceCategory)] = [
            (["переклад", "translat", "übersetzu", "dolmetsch", "перевод", "interpret"], .translation),
            (["документ", "document", "dokument", "довідк", "справк", "паспорт", "дозвіл", "permit", "bewillig"], .documents),
            (["репетит", "tutor", "nachhilfe", "урок", "lesson", "навчан", "math", "english", "deutsch", "мов"], .tutoring),
            (["програм", "develop", "web", "сайт", "app", "software", "it ", "комп'ютер", "computer", "код"], .it),
            (["макіяж", "makeup", "beauty", "nail", "нігт", "волосс", "hair", "стриж", "brows", "lash"], .beauty),
            (["прибир", "clean", "reinig", "пральн", "миття", "wash", "hauswart"], .cleaning),
            (["бухгалт", "account", "buchhalt", "steuer", "податк", "tax", "фінанс", "financ"], .accounting),
            (["юрист", "legal", "lawyer", "advokat", "rechts", "закон", "право", "law"], .legal),
            (["дит", "child", "baby", "nanny", "няня", "kinder", "betreuung", "догляд"], .childcare),
            (["переїзд", "moving", "umzug", "transport", "вантаж", "delivery", "lieferung"], .moving),
            (["ремонт", "repair", "reparatur", "сантехн", "plumb", "electric", "handwerk", "fix"], .repair),
        ]

        for entry in mapping {
            if entry.keywords.contains(where: { lower.contains($0) }) {
                let newSuggested = entry.category
                if suggestedCategory != newSuggested || !categorySuggestionVisible {
                    suggestedCategory = newSuggested
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) {
                        categorySuggestionVisible = true
                    }
                }
                return
            }
        }

        withAnimation { categorySuggestionVisible = false }
    }

    // MARK: - Submit

    private func submit() async {
        guard isValid, !isSubmitting else { return }
        isSubmitting = true

        let payload = ServiceListingCreate(
            listingType: listingType,
            title: title.trimmingCharacters(in: .whitespaces),
            description: description.trimmingCharacters(in: .whitespaces),
            category: (isItem ? itemCategory?.rawValue : category?.rawValue) ?? ServiceCategory.other.rawValue,
            canton: canton,
            // The server goes by this one, not by `canton`.
            subdivisionCode: canton,
            priceInfo: listingType == .service && !priceInfo.isEmpty ? priceInfo : nil,
            priceChf: listingType == .item && !isFreeItem ? parsedPrice : nil,
            priceMinor: listingType == .item && !isFreeItem ? parsedPrice.map { $0 * 100 } : nil,
            isFree: listingType == .item && isFreeItem,
            condition: listingType == .item ? condition : nil,
            negotiable: listingType == .item && !isFreeItem && negotiable,
            contactType: contactType,
            contactValue: contact ?? contactValue.trimmingCharacters(in: .whitespaces),
            authorName: authorName.trimmingCharacters(in: .whitespaces),
            imageURLs: []
        )

        do {
            var payloadWithImages = payload
            try await ListingPhoto.upload($photos)
            payloadWithImages.imageURLs = photos.compactMap(\.path)
            let key = draftStore?.requestKey(for: payloadWithImages, form: form, photos: photos)
            _ = try await APIClient.createListing(payloadWithImages, key: key ?? UUID().uuidString)
            draftStore?.close()
            EventBus.shared.emit(GamEvent(
                type: .marketplaceContribution,
                metadata: [
                    "entityId": payload.title,
                    "title": "Service listing submitted"
                ]
            ))
            onCreated?()
            showSuccess = true
        } catch {
            if (error as NSError).code == 401 {
                errorMessage = "auth.session_expired".localized
            } else if (error as NSError).code == 402 {
                // Free accounts keep 3 live listings; Plus raises it to 20.
                await SubscriptionManager.shared.refreshEntitlements()
                showPlusPaywall = true
            } else {
                errorMessage = error.localizedDescription
            }
        }

        isSubmitting = false
    }
}

// MARK: - Canton Picker Sheet

struct CantonPickerSheet: View {
    @Binding var selectedCanton: String
    let country: ResidenceCountry
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var filtered: [AdministrativeArea] {
        let areas = CountryCatalog.subdivisions(for: country)
        if searchText.isEmpty { return areas }
        let lower = searchText.lowercased()
        return areas.filter {
            $0.code.lowercased().contains(lower) || $0.name.lowercased().contains(lower)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                JourneyPhotoBackground(imageName: JourneyBackdrop.market.rawValue, blurRadius: 8, darkness: 0.76)

                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filtered) { canton in
                            cantonRow(canton)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
            .searchable(text: $searchText, prompt: "marketplace.canton.search".localized)
            .navigationTitle(country.subdivisionTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel".localized) { dismiss() }
                }
            }
        }
        .journeyScreen(.market, darkness: 0.76)
        .presentationDetents([.large])
    }

    private func cantonRow(_ canton: AdministrativeArea) -> some View {
        let isSelected = selectedCanton == canton.code
        return Button {
            selectedCanton = canton.code
            dismiss()
        } label: {
            HStack(spacing: 14) {
                Text(country.flag)
                    .font(.title2)
                    .frame(width: 40, height: 40)
                    .background(
                        Circle()
                            .fill(isSelected
                                  ? Theme.Colors.primary.opacity(0.15)
                                  : Theme.Colors.adaptiveCard)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(canton.name)
                        .font(.body.weight(.medium))
                        .foregroundColor(Theme.Colors.textPrimary)
                    if canton.code != "all" {
                        Text(canton.code)
                            .font(.caption)
                            .foregroundColor(Theme.Colors.textTertiary)
                    }
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundColor(JourneyVisual.accentStrong)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isSelected
                          ? Theme.Colors.primary.opacity(0.08)
                          : Theme.Colors.adaptiveCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? Theme.Colors.primary.opacity(0.3) : Theme.Colors.adaptiveBorder.opacity(0.5), lineWidth: isSelected ? 1.5 : 0.5)
            )
        }
        .buttonStyle(.plain)
    }
}
