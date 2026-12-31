import SwiftUI
import PhotosUI

/// Every form the business screens can open. Most are the forms of the business workspace.
enum BusinessEditor: Identifiable {
    case profile, photos, quickReply, team, availability, document, plans, listing
    /// A new service, or the one to change.
    case service(BusinessServiceItem? = nil)
    /// A new customer, or the card to change.
    case client(BusinessClientItem? = nil)
    /// The day the owner is looking at.
    case booking(day: Date? = nil)
    /// The next visit of somebody who has been here: with the service, price and place of the last one.
    case again(BusinessClientItem, last: BusinessBooking?)
    /// Another time for a booking.
    case move(BusinessBooking)

    var id: String {
        switch self {
        case .service(let item): return "service-\(item?.id ?? "new")"
        case .client(let item): return "client-\(item?.id ?? "new")"
        case .booking: return "booking"
        case .again(let client, _): return "again-\(client.id)"
        case .move(let booking): return "move-\(booking.id)"
        default: return "\(self)"
        }
    }
}

private struct BusinessEditorSheets: ViewModifier {
    @Binding var editor: BusinessEditor?
    @EnvironmentObject private var store: BusinessModeStore

    func body(content: Content) -> some View {
        content.sheet(item: $editor, onDismiss: { Task { await store.load() } }) { sheet in
            switch sheet {
            case .profile:
                NavigationStack {
                    BusinessOnboardingFlow(model: store.model, startsAtIntro: false) { editor = nil }
                        .navigationTitle("business.growth.edit_page".localized)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("common.close".localized) { editor = nil } } }
                }
            case .photos: BusinessPhotoSheet().presentationDetents([.medium, .large])
            case .service(let item): BusinessServiceEditor(model: store.model, growth: store.growth, listings: store.listings, editing: item)
            case .booking(let day): BusinessBookingEditor(model: store.model, bookings: store.bookings, day: day)
            case .again(let client, let last): BusinessBookingEditor(model: store.model, bookings: store.bookings, client: client, last: last)
            case .move(let booking): BusinessMoveSheet(booking: booking)
            case .client(let item): BusinessClientEditor(model: store.model, editing: item, update: store.update)
            case .quickReply: BusinessQuickReplyEditor(model: store.model, growth: store.growth)
            case .team: BusinessTeamEditor(model: store.model, growth: store.growth)
            case .availability: BusinessAvailabilityEditor(model: store.model)
            case .document: BusinessDocumentEditor(model: store.model)
            case .plans: BusinessPlansView(growth: store.growth)
            case .listing: CreateListingView()
            }
        }
    }
}

extension View {
    func businessEditor(_ editor: Binding<BusinessEditor?>) -> some View { modifier(BusinessEditorSheets(editor: editor)) }
}

/// Logo and cover, nothing else: the full page form is too much for "add a photo".
private struct BusinessPhotoSheet: View {
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.dismiss) private var dismiss
    @State private var logo: PhotosPickerItem?
    @State private var cover: PhotosPickerItem?
    @State private var uploading: Slot?
    @State private var error: String?

    private enum Slot { case logo, cover }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                BusinessTitle(text: "bm.photos.title".localized, size: 30)
                Spacer()
                BusinessRoundButton(icon: "xmark", label: "common.close".localized) { dismiss() }
            }
            HStack(alignment: .top, spacing: 12) {
                picker(.logo, title: "business.field.logo".localized, url: store.profile?.logoURL, selection: $logo).frame(width: 128)
                picker(.cover, title: "business.field.cover".localized, url: store.profile?.coverURL, selection: $cover)
            }
            Text(error ?? "bm.photos.note".localized)
                .font(.system(size: 15))
                .foregroundStyle(error == nil ? JourneyVisual.secondaryText : JourneyVisual.coral)
            Spacer(minLength: 0)
            BusinessPrimaryButton(title: "bm.done.button".localized, isBusy: uploading != nil) { dismiss() }
        }
        .padding(20)
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .onChange(of: logo) { _, item in upload(item, .logo) }
        .onChange(of: cover) { _, item in upload(item, .cover) }
    }

    private func picker(_ slot: Slot, title: String, url: String?, selection: Binding<PhotosPickerItem?>) -> some View {
        let fallback = store.category.coverAsset
        return PhotosPicker(selection: selection, matching: .images) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(JourneyVisual.softSurface)
                if let resolved = url.flatMap(APIClient.resolveMediaURL) {
                    JourneyRemoteImage(url: resolved, fallbackAsset: fallback)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: slot == .logo ? "app.badge" : "photo").font(.system(size: 24, weight: .semibold))
                        Text(title).font(.system(size: 15, weight: .bold))
                    }
                    .foregroundStyle(JourneyVisual.primaryText)
                }
                if uploading == slot {
                    Color.black.opacity(0.35)
                    ProgressView().tint(.white)
                }
            }
            .frame(height: 128)
            .cropped(to: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
        }
        .accessibilityLabel(title)
    }

    private func upload(_ item: PhotosPickerItem?, _ slot: Slot) {
        guard let item, let profile = store.profile else { return }
        uploading = slot
        error = nil
        Task {
            defer { uploading = nil }
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let jpeg = UIImage(data: data)?.businessResized(maxSide: slot == .logo ? 600 : 1600).jpegData(compressionQuality: 0.82) else { return }
                let url = try await APIClient.uploadMarketplaceImage(data: jpeg, filename: "business-\(slot == .logo ? "logo" : "cover").jpg")
                var payload = BusinessProfilePayload(profile: store.profile ?? profile)
                if slot == .logo { payload.logoURL = url } else { payload.coverURL = url }
                if !(await store.savePage(payload)) {
                    error = store.notice
                    store.notice = nil
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
