import CryptoKit
import SwiftUI

/// What is typed into a form that posts something.
protocol PostingForm: Codable, Equatable {
    /// Nothing in it that would be a pity to lose.
    var isBlank: Bool { get }
}

/// Stays the same while the same content is sent again, so that the server can tell a second try from a second listing.
struct PostingKey: Codable, Equatable {
    let value: String
    private let content: String

    init(for payload: some Encodable, after last: PostingKey?) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let hash = (try? encoder.encode(payload)).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } ?? UUID().uuidString
        value = last.flatMap { $0.content == hash ? $0.value : nil } ?? UUID().uuidString
        content = hash
    }
}

/// The form that was not sent yet, one of each kind for every account. It stays on this phone and is never sent by itself.
@MainActor
final class PostingDraftStore<Form: PostingForm> {
    private struct Saved: Codable {
        let country: String
        let form: Form
        let key: PostingKey?
    }

    private let file: URL
    private var key: PostingKey?
    private var isClosed: Bool

    /// The account is the one the form was opened with, even if the session ends while it is being filled in.
    init(kind: String) {
        file = AccountScopedStorage.fileURL(named: "draft-\(kind).json")
        isClosed = Self.isUITest
    }

    init(file: URL) {
        self.file = file
        isClosed = false
    }

    /// The UI tests start from an empty form every time.
    private static var isUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["CITY_TEST_PAGE"] != nil
        #else
        false
        #endif
    }

    /// The form, and whether its region is one of the country the app is set to now.
    func read() -> (form: Form, isSameCountry: Bool)? {
        guard !isClosed, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return nil }
        key = saved.key
        return (saved.form, saved.country == APIClient.countryCode)
    }

    func save(_ form: Form, photos: [ListingPhoto] = []) {
        guard !isClosed else { return }
        guard !form.isBlank else { return remove() }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        for photo in photos {
            let url = photoFile(photo.id)
            guard let data = photo.picked?.data, !FileManager.default.fileExists(atPath: url.path) else { continue }
            try? data.write(to: url, options: .atomic)
        }
        removePhotos(except: Set(photos.map { photoFile($0.id).lastPathComponent }))
        guard let data = try? JSONEncoder().encode(Saved(country: APIClient.countryCode, form: form, key: key)) else { return }
        try? data.write(to: file, options: .atomic)
    }

    func photo(id: String, path: String?) -> ListingPhoto? {
        let picked = (try? Data(contentsOf: photoFile(id))).flatMap { data in UIImage(data: data).map { ListingPhoto.Picked(image: $0, data: data) } }
        return picked == nil && path == nil ? nil : ListingPhoto(id: id, path: path, picked: picked)
    }

    /// The key to send this payload with. Saved with the form right away: the app may be closed before the answer comes.
    func requestKey(for payload: some Encodable, form: Form, photos: [ListingPhoto] = []) -> String {
        let next = PostingKey(for: payload, after: key)
        key = next
        save(form, photos: photos)
        return next.value
    }

    func remove() {
        key = nil
        try? FileManager.default.removeItem(at: file)
        removePhotos(except: [])
    }

    /// The form was sent, so nothing of it is kept from here on.
    func close() {
        guard !isClosed else { return }
        remove()
        isClosed = true
    }

    private var photoPrefix: String { file.deletingPathExtension().lastPathComponent + "-photo-" }

    private func photoFile(_ id: String) -> URL { file.deletingLastPathComponent().appendingPathComponent("\(photoPrefix)\(id).jpg") }

    private func removePhotos(except kept: Set<String>) {
        let folder = file.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(photoPrefix) && !kept.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}

extension View {
    /// Saves the form a moment after the last change, and at once when the page or the app goes away.
    func keepsDraft<Form: PostingForm>(_ form: Form, photos: [ListingPhoto] = [], in store: PostingDraftStore<Form>?) -> some View {
        modifier(DraftKeeper(form: form, photos: photos, store: store))
    }
}

private struct DraftKeeper<Form: PostingForm>: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    let form: Form
    let photos: [ListingPhoto]
    let store: PostingDraftStore<Form>?

    func body(content: Content) -> some View {
        content
            .task(id: form) {
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { store?.save(form, photos: photos) }
            }
            .onChange(of: scenePhase) { _, phase in if phase != .active { store?.save(form, photos: photos) } }
            .onDisappear { store?.save(form, photos: photos) }
    }
}

/// On top of a form that was started earlier.
struct PostingDraftNote: View {
    let startOver: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil.and.list.clipboard")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(JourneyVisual.accentStrong)
                .accessibilityHidden(true)
            Text("posting.draft.restored".localized)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("posting.draft.start_over".localized, action: startOver)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(JourneyVisual.accentText)
                .frame(minHeight: 44)
                .accessibilityIdentifier("posting.draft.start_over")
        }
        .padding(.leading, 14)
        .padding(.trailing, 14)
        .background(JourneyVisual.lime.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
