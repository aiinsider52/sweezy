import SwiftUI

/// The page of a person who offers something: the market square of the country, their face on its edge,
/// a few facts and everything they offer as a shop window of photos.
struct PublicProfileView: View {
    let userID: String
    let listingID: String?
    let conversationID: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var profile: PublicUserProfile?
    @State private var errorMessage: String?
    @State private var selectedListing: PublicProfileListing?
    @State private var filter: ListingType?
    @State private var isCollapsed = false

    /// Taller on an iPad, where the same picture is scaled up and would lose its heads.
    private var heroHeight: CGFloat { sizeClass == .regular ? 460 : 300 }
    private static let sheetOverlap: CGFloat = 34

    init(userID: String, listingID: String?, conversationID: String?) {
        self.userID = userID
        self.listingID = listingID
        self.conversationID = conversationID
    }

    #if DEBUG
    /// A filled page that asks the server for nothing.
    init(sample: PublicUserProfile) {
        self.init(userID: sample.userID, listingID: nil, conversationID: nil)
        _profile = State(initialValue: sample)
    }
    #endif

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                hero
                sheet
                    .padding(.top, -Self.sheetOverlap)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .onScrollGeometryChange(for: Bool.self) { [heroHeight] geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > heroHeight + 30
        } action: { _, collapsed in
            isCollapsed = collapsed
        }
        .overlay(alignment: .top) { topBar }
        .task { if profile == nil { await load() } }
        .fullScreenCover(item: $selectedListing) { listing in
            ListingDetailView(listingId: listing.id)
        }
        .interactiveSwipeBackEnabled()
    }

    // MARK: - Top

    private var hero: some View {
        Color.clear
            .frame(height: heroHeight)
            .overlay {
                FestiveCityPicture(name: CityArtwork.name("market"))
                    .visualEffect { content, geometry in
                        // Pulling down enlarges the picture instead of showing a gap above it.
                        let pull = max(0, geometry.frame(in: .scrollView).minY)
                        return content.scaleEffect(1 + pull / max(geometry.size.height, 1), anchor: .bottom)
                    }
            }
            .overlay(alignment: .top) {
                LinearGradient(colors: [JourneyVisual.pageBackground.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 100)
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .frame(width: 44, height: 44)
                    .background(Theme.Colors.card.opacity(0.94), in: Circle())
                    .overlay(Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
            .accessibilityLabel("common.back".localized)
            .accessibilityIdentifier("profile.back")

            Text(profile?.displayName ?? "")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(JourneyVisual.primaryText)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(isCollapsed ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background {
            JourneyVisual.pageBackground
                .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.softBorder).frame(height: 0.5) }
                .ignoresSafeArea(edges: .top)
                .opacity(isCollapsed ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.2), value: isCollapsed)
    }

    // MARK: - Sheet

    private var sheet: some View {
        VStack(spacing: 26) {
            if let profile {
                identity(profile)
                if profile.activeListings.isEmpty {
                    PublicProfileMessage(
                        picture: "spot-no-offers",
                        title: "profile.listings.empty.title".localized,
                        text: "profile.listings.empty.body".localized
                    )
                } else {
                    listings(profile)
                }
            } else if let errorMessage {
                PublicProfileMessage(
                    picture: "spot-offline",
                    title: "profile.error.title".localized,
                    text: errorMessage,
                    retry: { Task { await load() } }
                )
                .padding(.top, 24)
            } else {
                PublicProfileSkeleton()
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 32)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34, style: .continuous)
                .fill(JourneyVisual.pageBackground)
                .shadow(color: .black.opacity(0.1), radius: 16, y: -6)
        }
    }

    private func identity(_ profile: PublicUserProfile) -> some View {
        VStack(spacing: 0) {
            PublicProfileAvatar(profile: profile)
                .padding(.top, -PublicProfileAvatar.side / 2)

            Text(profile.displayName)
                .font(.system(.title, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(JourneyVisual.primaryText)
                .multilineTextAlignment(.center)
                .padding(.top, 14)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 14) {
                if profile.isVerified {
                    Text("profile.verified".localized)
                        .foregroundStyle(JourneyVisual.accentText)
                }
                if let rating = profile.averageRating {
                    Label(
                        "\(rating.formatted(.number.precision(.fractionLength(1)).locale(locale))) (\(profile.reviewCount))",
                        systemImage: "star.fill"
                    )
                    .foregroundStyle(JourneyVisual.primaryText)
                }
            }
            .font(.system(.subheadline, weight: .semibold))
            .labelIconToTitleSpacing(6)
            .padding(.top, 6)

            facts(profile)
                .padding(.top, 20)
        }
    }

    private func facts(_ profile: PublicUserProfile) -> some View {
        let cells = [
            ("profile.fact.listings".localized, "\(profile.activeListings.count)"),
            profile.placeText.map { ("marketplace.detail.location".localized, $0) },
            profile.memberSince(locale: locale).map { ("profile.fact.since".localized, $0) }
        ].compactMap { $0 }
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                if index > 0, !typeSize.isAccessibilitySize {
                    Rectangle().fill(JourneyVisual.softBorder).frame(width: 1, height: 34)
                }
                VStack(spacing: 3) {
                    Text(cell.1)
                        .font(.system(.body, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                    Text(cell.0)
                        .font(.system(.caption, weight: .medium))
                        .foregroundStyle(JourneyVisual.secondaryText)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 15)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - Shop window

    private var isWide: Bool { sizeClass == .regular }

    private func listings(_ profile: PublicUserProfile) -> some View {
        let shown = profile.activeListings.filter { filter == nil || $0.type == filter }
        // On a phone the first one stands large when that leaves full pairs below it.
        let leads = !isWide && (typeSize.isAccessibilitySize || !shown.count.isMultiple(of: 2))
        let rest = leads ? Array(shown.dropFirst()) : shown
        return VStack(alignment: .leading, spacing: 16) {
            Text("profile.listings.title".localized)
                .font(.system(.title2, weight: .bold))
                .tracking(-0.3)
                .foregroundStyle(JourneyVisual.primaryText)
                .accessibilityAddTraits(.isHeader)

            if profile.offersBothKinds { filters(profile) }

            if leads, let first = shown.first {
                PublicProfileFeatureCard(listing: first) { selectedListing = first }
                    .id(first.id)
                    .journeyEntrance(delay: 0.08)
                    .padding(.bottom, 10)
            }

            LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                ForEach(Array(rest.enumerated()), id: \.element.id) { index, listing in
                    PublicProfileTile(listing: listing, showsPlace: profile.hasSeveralPlaces) { selectedListing = listing }
                        .journeyEntrance(delay: 0.12 + Double(index) * 0.04)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var columns: [GridItem] {
        let count = typeSize.isAccessibilitySize ? 1 : (isWide ? 3 : 2)
        return Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: count)
    }

    private func filters(_ profile: PublicUserProfile) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(nil, "posting.all", profile)
                filterChip(.service, "marketplace.mode.services", profile)
                filterChip(.item, "journey.marketplace.mode.items", profile)
            }
        }
        .scrollClipDisabled()
    }

    private func filterChip(_ type: ListingType?, _ key: String, _ profile: PublicUserProfile) -> some View {
        let count = profile.activeListings.filter { type == nil || $0.type == type }.count
        return JourneyFilterChip(title: "\(key.localized) \(count)", isSelected: filter == type) {
            withAnimation(.snappy(duration: 0.28)) { filter = type }
        }
        .accessibilityAddTraits(filter == type ? .isSelected : [])
        .accessibilityIdentifier("profile.filter.\(type?.rawValue ?? "all")")
    }

    private func load() async {
        errorMessage = nil
        do {
            profile = try await ChatAPI.publicProfile(
                userID: userID,
                listingID: listingID,
                conversationID: conversationID
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Avatar

private struct PublicProfileAvatar: View {
    static let side: CGFloat = 116
    let profile: PublicUserProfile
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false

    var body: some View {
        CachedAsyncImage(url: profile.avatarURL.flatMap(APIClient.resolveMediaURL), size: .thumbnail) { initials }
            .frame(width: Self.side - 12, height: Self.side - 12)
            .cropped(to: Circle())
            .padding(6)
            .background {
                Circle().fill(JourneyVisual.pageBackground)
                    .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
            }
            .overlay(alignment: .bottomTrailing) {
                if profile.isVerified {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(JourneyVisual.black, JourneyVisual.lime)
                        .padding(3)
                        .background(JourneyVisual.pageBackground, in: Circle())
                        .scaleEffect(landed ? 1 : 0.2)
                        .rotationEffect(.degrees(landed ? 0 : -50))
                }
            }
            .onAppear {
                guard !landed else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.6).delay(0.25)) { landed = true }
            }
            .accessibilityHidden(true)
    }

    private var initials: some View {
        Text(profile.initials)
            .font(.system(size: 42, weight: .bold))
            .foregroundStyle(JourneyVisual.black)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(JourneyVisual.lime)
    }
}

// MARK: - Cards

/// The first offer, as wide as the page. Its words stand below the photo: many photos are posters with words of their own.
private struct PublicProfileFeatureCard: View {
    let listing: PublicProfileListing
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        JourneyRemoteImage(url: listing.coverURL, fallbackAsset: listing.fallbackAsset, size: .card)
                    }
                    .overlay(alignment: .topTrailing) { PublicProfilePhotoCount(count: listing.imageURLs.count) }
                    .cropped(to: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(JourneyVisual.hairline, lineWidth: 1))

                VStack(alignment: .leading, spacing: 10) {
                    Text(listing.title)
                        .font(.system(.title3, weight: .bold))
                        .tracking(-0.2)
                        .foregroundStyle(JourneyVisual.primaryText)
                        .multilineTextAlignment(.leading)
                    Text(listing.priceText)
                        .font(.system(.subheadline, weight: .bold))
                        .foregroundStyle(JourneyVisual.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(JourneyVisual.lime, in: Capsule())
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("marketplace.open".localized)
        .accessibilityIdentifier("profile.listing.\(listing.id)")
    }
}

private struct PublicProfileTile: View {
    let listing: PublicProfileListing
    let showsPlace: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        JourneyRemoteImage(url: listing.coverURL, fallbackAsset: listing.fallbackAsset, size: .tile)
                    }
                    .overlay(alignment: .topTrailing) { PublicProfilePhotoCount(count: listing.imageURLs.count) }
                    .cropped(to: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(JourneyVisual.hairline, lineWidth: 1))

                VStack(alignment: .leading, spacing: 4) {
                    Text(listing.title)
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                    // A real amount is worth more attention than "by arrangement".
                    Text(listing.priceText)
                        .font(.system(.subheadline, weight: listing.hasAmount ? .bold : .medium))
                        .foregroundStyle(listing.hasAmount ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if showsPlace {
                        Label(listing.placeText, systemImage: "mappin")
                            .font(.system(.caption, weight: .medium))
                            .foregroundStyle(JourneyVisual.secondaryText)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("marketplace.open".localized)
        .accessibilityIdentifier("profile.listing.\(listing.id)")
    }
}

private struct PublicProfilePhotoCount: View {
    let count: Int

    var body: some View {
        if count > 1 {
            Label("\(count)", systemImage: "photo.on.rectangle")
                .font(.system(size: 12, weight: .bold))
                .labelIconToTitleSpacing(4)
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(.black.opacity(0.5), in: Capsule())
                .padding(10)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Other states

private struct PublicProfileMessage: View {
    let picture: String
    let title: String
    let text: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Image(picture)
                .resizable()
                .scaledToFit()
                .frame(height: 170)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(.title3, weight: .bold))
                .foregroundStyle(JourneyVisual.primaryText)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(JourneyVisual.secondaryText)
            if let retry {
                Button(action: retry) {
                    Text("common.retry".localized)
                        .font(.system(.body, weight: .bold))
                        .foregroundStyle(JourneyVisual.black)
                        .padding(.horizontal, 26)
                        .frame(minHeight: 50)
                        .background(JourneyVisual.lime, in: Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                .padding(.top, 10)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

/// The shape of the page while it loads, so nothing jumps when the person appears.
private struct PublicProfileSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    var body: some View {
        VStack(spacing: 14) {
            Circle()
                .fill(JourneyVisual.softSurface)
                .padding(6)
                .background(JourneyVisual.pageBackground, in: Circle())
                .frame(width: PublicProfileAvatar.side, height: PublicProfileAvatar.side)
                .padding(.top, -PublicProfileAvatar.side / 2)
            block(height: 28).frame(width: 170)
            block(height: 68, radius: 22)
            block(height: 264, radius: 26)
        }
        .opacity(dimmed ? 0.55 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dimmed = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("profile.loading".localized)
    }

    private func block(height: CGFloat, radius: CGFloat = 10) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(JourneyVisual.softSurface)
            .frame(height: height)
    }
}
