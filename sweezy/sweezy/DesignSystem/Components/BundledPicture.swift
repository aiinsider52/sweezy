import SwiftUI
import UIKit
import os

/// A picture that ships with the app, shown small. `Image` decodes the whole file on the way to the screen, which
/// for a list of covers means megabytes per row and a hitch while scrolling; this makes a copy of the size that is
/// needed away from the main thread and keeps it for the next time. It fills its frame.
struct BundledPicture: View {
    let name: String
    let size: RemoteImageSize
    /// Held here as well as in the shared cache, which may empty itself while the picture is on screen.
    @State private var loaded: (name: String, image: UIImage)?

    init(name: String, size: RemoteImageSize) {
        self.name = name
        self.size = size
        _loaded = State(initialValue: Self.ready(name, size).map { (name, $0) })
    }

    /// Until the right size is made, any copy at hand stands in for it.
    private var image: UIImage? {
        if let loaded, loaded.name == name { return loaded.image }
        return ImageMemoryCache.shared.anyImage(for: Self.key(name))
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                ImageLoadingTone()
            }
        }
        .animation(.easeOut(duration: 0.15), value: image != nil)
        .task(id: name) {
            guard loaded?.name != name else { return }
            if let ready = Self.ready(name, size) {
                loaded = (name, ready)
            } else if let made = await Self.make(name, size) {
                loaded = (name, made)
            }
        }
    }

    nonisolated private static func key(_ name: String) -> URL { URL(filePath: "/bundled/\(name)") }

    static func ready(_ name: String, _ size: RemoteImageSize) -> UIImage? {
        ImageMemoryCache.shared.image(for: key(name), size: size)
    }

    nonisolated private static let running = OSAllocatedUnfairLock(initialState: [String: Task<UIImage?, Never>]())

    /// Rows that ask for the same picture at the same moment share the work.
    nonisolated static func make(_ name: String, _ size: RemoteImageSize) async -> UIImage? {
        let id = "\(size.rawValue)|\(name)"
        let task = running.withLock { tasks in
            if let task = tasks[id] { return task }
            let task = Task.detached(priority: .userInitiated) {
                let image = shrink(name, size)
                running.withLock { $0[id] = nil }
                return image
            }
            tasks[id] = task
            return task
        }
        return await task.value
    }

    nonisolated private static func shrink(_ name: String, _ size: RemoteImageSize) -> UIImage? {
        guard let original = UIImage(named: name) else { return nil }
        let longest = max(original.size.width, original.size.height) * original.scale
        let ratio = min(1, CGFloat(size.rawValue) / longest)
        let target = CGSize(width: (original.size.width * ratio).rounded(), height: (original.size.height * ratio).rounded())
        let image = (ratio < 1 ? original.preparingThumbnail(of: target) : original.preparingForDisplay()) ?? original
        ImageMemoryCache.shared.insert(image, for: key(name), size: size)
        return image
    }
}
