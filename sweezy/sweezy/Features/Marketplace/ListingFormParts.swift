import PhotosUI
import SwiftUI
import UIKit

// The parts of a listing that are filled in the same way when it is created and when it is changed.

/// A photo of a listing: one the server has already, or one picked just now.
struct ListingPhoto: Identifiable, Equatable {
    struct Picked {
        let image: UIImage
        let data: Data
    }

    let id: String
    /// Where the server keeps it. Nil until a picked photo is uploaded.
    private(set) var path: String?
    let picked: Picked?

    init(path: String) {
        id = path
        self.path = path
        picked = nil
    }

    init(picked: Picked) {
        id = UUID().uuidString
        self.picked = picked
    }

    /// A photo of a form that was put aside.
    init(id: String, path: String?, picked: Picked?) {
        self.id = id
        self.path = path
        self.picked = picked
    }

    static func == (lhs: ListingPhoto, rhs: ListingPhoto) -> Bool { lhs.id == rhs.id }

    /// Uploads what the server does not have yet. A second try goes on where the first one stopped.
    @MainActor
    static func upload(_ photos: Binding<[ListingPhoto]>) async throws {
        for photo in photos.wrappedValue {
            guard photo.path == nil, let picked = photo.picked else { continue }
            let path = try await APIClient.uploadMarketplaceImage(data: picked.data, filename: "listing-\(photo.id).jpg")
            if let index = photos.wrappedValue.firstIndex(of: photo) { photos.wrappedValue[index].path = path }
        }
    }

    /// Small enough to upload, off the main thread.
    nonisolated static func prepare(_ data: Data) async -> Picked? {
        await Task.detached(priority: .userInitiated) {
            guard let original = UIImage(data: data) else { return nil }
            let largestSide = max(original.size.width, original.size.height)
            let scale = min(1, 1800 / max(1, largestSide))
            let size = CGSize(width: max(1, original.size.width * scale), height: max(1, original.size.height * scale))
            // Pixels, not points: at the screen's 3x scale the "smaller" photo came out larger than the original.
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                original.draw(in: CGRect(origin: .zero, size: size))
            }
            return image.jpegData(compressionQuality: 0.82).map { Picked(image: image, data: $0) }
        }.value
    }
}

/// The photos in a row, the first one being the cover. A tap on another one puts it first.
struct ListingPhotosRow: View {
    @Binding var photos: [ListingPhoto]
    @State private var selection: [PhotosPickerItem] = []
    /// Some picture of the last choice could not be read.
    @State private var failed = false

    private static let side: CGFloat = 76
    private var room: Int { max(0, ListingDraft.Limit.photos - photos.count) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if room > 0 {
                        PhotosPicker(selection: $selection, maxSelectionCount: room, matching: .images) { addTile }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("listings.photos.add")
                    }
                    if photos.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("marketplace.photos_placeholder".localized(with: ListingDraft.Limit.photos))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(JourneyVisual.primaryText)
                            Text("marketplace.photos_hint".localized)
                                .font(.system(size: 12))
                                .foregroundColor(JourneyVisual.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(width: 250, alignment: .leading)
                        .padding(.leading, 4)
                    }
                    ForEach(photos) { photo in
                        thumbnail(photo, isCover: photo == photos.first)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 1)
            }
            .scrollClipDisabled()

            if failed {
                Label("chat.photo.unreadable".localized, systemImage: "exclamationmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.Colors.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }

            if photos.count > 1 {
                Text("marketplace.photo_make_cover_hint".localized)
                    .font(.system(size: 12))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        .onChange(of: selection.map(\.itemIdentifier)) { _, _ in
            Task { await add(selection) }
        }
    }

    private var addTile: some View {
        VStack(spacing: 4) {
            Image(systemName: "camera.fill").font(.system(size: 18, weight: .semibold))
            Text(photos.isEmpty ? "marketplace.create.add_photo".localized : "\(photos.count)/\(ListingDraft.Limit.photos)")
                .font(.system(size: 11, weight: .bold))
        }
        .foregroundColor(JourneyVisual.accentText)
        .frame(width: Self.side, height: Self.side)
        .background(JourneyVisual.lime.opacity(0.22), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(JourneyVisual.accentStrong.opacity(0.4), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        )
    }

    private func thumbnail(_ photo: ListingPhoto, isCover: Bool) -> some View {
        Button {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                photos = [photo] + photos.filter { $0 != photo }
            }
        } label: {
            ListingPhotoImage(photo: photo, size: .thumbnail) { JourneyVisual.softSurface }
                .frame(width: Self.side, height: Self.side)
                .cropped(to: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    if isCover {
                        Text("marketplace.photo_cover".localized)
                            .font(.system(size: 8, weight: .black))
                            .foregroundColor(.black)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, 6)
                            .frame(height: 16)
                            .background(JourneyVisual.lime, in: Capsule())
                            .padding(4)
                    }
                }
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .disabled(isCover)
        .accessibilityLabel((isCover ? "marketplace.photo_is_cover" : "marketplace.photo_make_cover").localized)
        .overlay(alignment: .topTrailing) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { photos.removeAll { $0 == photo } }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white, Color.black.opacity(0.55))
                    .padding(3)
            }
            .accessibilityLabel("marketplace.photo_remove".localized)
        }
    }

    private func add(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        selection = []
        failed = false
        for item in items.prefix(room) {
            guard let data = try? await item.loadTransferable(type: Data.self), let picked = await ListingPhoto.prepare(data) else {
                failed = true
                continue
            }
            guard room > 0 else { break }
            withAnimation(.easeOut(duration: 0.2)) { photos.append(ListingPhoto(picked: picked)) }
        }
    }
}

/// The photo itself, wherever it is.
struct ListingPhotoImage<Placeholder: View>: View {
    let photo: ListingPhoto?
    let size: RemoteImageSize
    @ViewBuilder let placeholder: () -> Placeholder

    var body: some View {
        if let image = photo?.picked?.image {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            let url = photo?.path.flatMap(APIClient.resolveMediaURL)
            CachedAsyncImage(url: url, size: size, showsPlaceholderWhileLoading: false, placeholder: placeholder)
                .id(url)
        }
    }
}

/// The poster of a listing: its photo, or what stands in for one. Services get the picture others see in the feed,
/// goods the sign of their category, because a photo of something else would be misleading.
struct ListingCover: View {
    let listing: ServiceListing
    let photo: ListingPhoto?

    var body: some View {
        ListingPhotoImage(photo: photo, size: .card) {
            if listing.listingType == .service {
                JourneyRemoteImage(url: nil, fallbackAsset: listing.marketplaceFallbackAsset)
            } else {
                listing.categorySwatch.fill
                    .overlay {
                        // In the upper half, clear of the name.
                        GeometryReader { poster in
                            Image(systemName: listing.categoryIcon)
                                .font(.system(size: poster.size.height * 0.36, weight: .bold))
                                .foregroundStyle(listing.categorySwatch.ink.opacity(0.85))
                                .position(x: poster.size.width / 2, y: poster.size.height * 0.32)
                        }
                    }
            }
        }
    }
}

/// The price in large letters and the region, for the black stub of a ticket.
struct ListingTicketStub: View {
    @Environment(\.locale) private var locale

    let price: String
    /// White while there is no price to speak of.
    let isPriced: Bool
    let notes: [String]
    let country: ResidenceCountry
    let region: String

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(price)
                    .font(Editorial.display(isPriced ? 32 : 22))
                    .tracking(-0.8)
                    .monospacedDigit()
                    .foregroundColor(isPriced ? JourneyVisual.lime : .white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                    .contentTransition(.numericText())
                if !notes.isEmpty {
                    Text(notes.joined(separator: " · "))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white.opacity(0.6))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(country.subdivisionTitle.uppercased(with: locale))
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(0.8)
                    .foregroundColor(.white.opacity(0.55))
                Text(CountryCatalog.subdivisionName(country: country, code: region))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: 124, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: price)
        .animation(.easeOut(duration: 0.2), value: notes)
    }
}

/// What goods cost and what state they are in.
struct ItemPriceRows<Field: Hashable>: View {
    let currency: String
    @Binding var isFree: Bool
    @Binding var amount: String
    @Binding var negotiable: Bool
    @Binding var condition: ItemCondition?
    var focused: FocusState<Field?>.Binding
    let field: Field

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PostingSegmentTrack {
                PostingSegment("marketplace.create.sell".localized, icon: "banknote", selected: !isFree) { isFree = false }
                PostingSegment("marketplace.field.give_away".localized, icon: "gift.fill", selected: isFree) {
                    if focused.wrappedValue == field { focused.wrappedValue = nil }
                    isFree = true
                }
            }
            .padding(10)

            if !isFree {
                PostingDivider()
                HStack(spacing: 10) {
                    Text(currency)
                        .font(.system(size: 14, weight: .black))
                        .foregroundColor(JourneyVisual.accentText)
                    TextField("marketplace.field.item_price_placeholder".localized, text: $amount)
                        .focused(focused, equals: field)
                        .font(.system(size: 20, weight: .bold))
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("listings.price")
                        .id(field)
                        .onChange(of: amount) { _, value in
                            var digits = String(value.filter { ("0"..."9").contains($0) }.prefix(7))
                            if let number = Int(digits), number > ListingDraft.Limit.amount { digits = String(ListingDraft.Limit.amount) }
                            if digits != value { amount = digits }
                        }
                    negotiablePill
                }
                .padding(.horizontal, 14)
                .frame(height: 54)
            }

            PostingDivider()
            HStack(spacing: 10) {
                Text("marketplace.field.condition".localized)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText)
                PostingSegmentTrack {
                    ForEach(ItemCondition.allCases) { item in
                        PostingSegment(item.displayName, icon: nil, selected: condition == item) { condition = item }
                    }
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
        }
    }

    private var negotiablePill: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { negotiable.toggle() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: negotiable ? "checkmark" : "arrow.left.arrow.right")
                    .font(.system(size: 10, weight: .bold))
                Text("marketplace.price.negotiable".localized)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(negotiable ? .black : JourneyVisual.primaryText)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(negotiable ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
            .overlay(Capsule().stroke(negotiable ? Color.clear : JourneyVisual.softBorder))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .accessibilityLabel("marketplace.field.negotiable".localized)
        .accessibilityAddTraits(negotiable ? .isSelected : [])
    }
}

/// What a service costs, in the author's own words.
struct ServicePriceRow<Field: Hashable>: View {
    @Binding var text: String
    var focused: FocusState<Field?>.Binding
    let field: Field

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "banknote")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(JourneyVisual.accentStrong)
                .frame(width: 20)
            TextField("marketplace.field.price_placeholder".localized, text: $text)
                .focused(focused, equals: field)
                .font(.system(size: 16, weight: .medium))
                .submitLabel(.done)
                .accessibilityIdentifier("listings.price")
                .id(field)
                .onChange(of: text) { _, value in
                    if value.count > ListingDraft.Limit.price { text = String(value.prefix(ListingDraft.Limit.price)) }
                }
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = field }
    }
}
