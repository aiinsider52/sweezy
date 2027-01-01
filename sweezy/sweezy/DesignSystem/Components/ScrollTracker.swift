import SwiftUI

/// Where a page with a cover photo is scrolled to.
///
/// The page itself must not read these values in its `body`: they change on every frame of a scroll,
/// and reading them there would rebuild the whole page each time. Small child views read them instead,
/// so only the photo, the fading words or the top bar are updated.
@MainActor
@Observable
final class ScrollTracker {
    /// How far the page is pulled below its top; 0 while it scrolls normally.
    private(set) var pull: CGFloat = 0
    /// How far the page has moved up, counted until the cover is out of sight.
    private(set) var travelled: CGFloat = 0
    /// The cover has scrolled away, so the top bar becomes a paper bar with a title.
    private(set) var isCollapsed = false
    /// Most of the cover is still in view.
    private(set) var isCoverVisible = true

    @ObservationIgnored private let coverHeight: CGFloat

    init(coverHeight: CGFloat) {
        self.coverHeight = coverHeight
    }

    func update(offset: CGFloat, collapsesAt collapsePoint: CGFloat) {
        // Written only when they change: an equal value would still wake the views that read it.
        let pull = max(0, -offset)
        if pull != self.pull { self.pull = pull }
        let travelled = min(coverHeight, max(0, offset))
        if travelled != self.travelled { self.travelled = travelled }
        let isCollapsed = offset > collapsePoint
        if isCollapsed != self.isCollapsed { self.isCollapsed = isCollapsed }
        let isCoverVisible = offset < coverHeight * 0.6
        if isCoverVisible != self.isCoverVisible { self.isCoverVisible = isCoverVisible }
    }
}

/// A top bar that is redrawn only when the cover scrolls out of view or back in.
struct CollapsingBar<Bar: View>: View {
    let tracker: ScrollTracker
    @ViewBuilder let bar: (_ isCollapsed: Bool) -> Bar

    var body: some View { bar(tracker.isCollapsed) }
}

/// Content whose size follows the pull of the page.
struct PullStretch<Content: View>: View {
    let tracker: ScrollTracker
    @ViewBuilder let content: (_ pull: CGFloat) -> Content

    var body: some View { content(tracker.pull) }
}

private struct FadesWithScroll: ViewModifier {
    let tracker: ScrollTracker
    let distance: CGFloat

    func body(content: Content) -> some View {
        content.opacity(max(0, 1 - Double(tracker.travelled / distance)))
    }
}

extension View {
    /// Fades out over the first `distance` points of scrolling.
    func fades(with tracker: ScrollTracker, over distance: CGFloat) -> some View {
        modifier(FadesWithScroll(tracker: tracker, distance: distance))
    }
}
