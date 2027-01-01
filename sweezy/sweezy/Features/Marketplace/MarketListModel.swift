import Foundation

/// A list of the market that loads page by page. The latest choice of filters and words always wins over a request that
/// is still running, and the last full first page stays on the phone for when the server does not answer.
@MainActor
class MarketListModel<Item: Codable & Identifiable & Sendable>: ObservableObject where Item.ID == String {
    struct Page {
        let items: [Item]
        let pages: Int
        let total: Int
    }

    /// What a list was loaded with.
    private struct Choice: Equatable {
        let filter: String
        let words: String
    }

    /// What was loaded, in the order of the server. While somebody is typing, `visibleItems` is already narrowed down.
    @Published var items: [Item] = []
    @Published private(set) var isLoading = false
    @Published private(set) var hasMore = true
    /// What is shown is an older copy, because the server did not answer.
    @Published private(set) var isShowingStaleData = false
    @Published private(set) var error: Error?
    @Published var searchText = ""

    /// When the first page last came from the server.
    private(set) var loadedAt: Date?
    /// How old what is shown is.
    private(set) var savedAt: Date?
    /// How many there are on the server for this choice.
    private var total: Int?
    private var nextPage = 1
    private var shown: Choice?
    private var loading: Task<Void, Never>?
    private let cacheFolder: URL

    init(cacheFolder: URL = MarketCache.folder) {
        self.cacheFolder = cacheFolder
    }

    // MARK: What each list brings

    /// The part of the market, for the name of the copy.
    var kind: String { fatalError("Every list has a kind") }
    /// The chosen filters in one text, empty without any.
    var filter: String { "" }
    func fetch(page: Int, perPage: Int, search: String?) async throws -> Page { fatalError("Every list knows its address") }
    /// For the copy on the phone, which is kept without filters.
    func fitsFilter(_ item: Item) -> Bool { true }
    /// Everything about an item that can be searched for.
    func searchableText(_ item: Item) -> [String] { [] }

    // MARK: What to show

    /// The server takes no more than 80 characters.
    private var words: String { String(String.UnicodeScalarView(searchText.trimmed.unicodeScalars.prefix(80))) }
    private var choice: Choice { Choice(filter: filter, words: words) }

    var visibleItems: [Item] { words.isEmpty ? items : items.filter { Self.contains(words, in: searchableText($0)) } }

    /// The number next to the title. Nothing while only a part of the search is known.
    var count: Int? {
        if words.isEmpty { return total ?? visibleItems.count }
        return hasMore ? nil : visibleItems.count
    }

    var isSearching: Bool { !words.isEmpty }
    var isFirstLoad: Bool { visibleItems.isEmpty && (isLoading || shown == nil && error == nil) }
    /// There is nothing to show because the server did not answer, not because there is nothing.
    var isUnavailable: Bool { !isLoading && error != nil && visibleItems.isEmpty }
    var hasFailedToContinue: Bool { !isLoading && error != nil && !isShowingStaleData && !visibleItems.isEmpty }

    /// "Couldn't update. Showing what was saved at 14:20."
    var staleText: String? {
        guard isShowingStaleData, let savedAt else { return nil }
        let day: Date.FormatStyle.DateStyle = Calendar.current.isDateInToday(savedAt) ? .omitted : .abbreviated
        let style = Date.FormatStyle(date: day, time: .shortened, locale: AppLanguage.current.locale)
        return "market.stale".localized(with: savedAt.formatted(style))
    }

    /// Every word has to be somewhere, in any order: the same rule as on the server.
    static func contains(_ words: String, in texts: [String]) -> Bool {
        words.split(separator: " ").allSatisfy { word in
            texts.contains { $0.range(of: word, options: .caseInsensitive) != nil }
        }
    }

    // MARK: Loading

    func refresh() async { await start(from: 1).value }

    func applyFilters() async { await refresh() }

    func loadMore() async {
        guard hasMore, !isLoading, shown == choice else { return }
        await start(from: nextPage).value
    }

    /// Waits until the typing stops.
    func searchChanged() {
        guard shown != choice || error != nil else {
            // Back to what is on the page already.
            loading?.cancel()
            isLoading = false
            return
        }
        _ = start(from: 1, after: .milliseconds(350))
    }

    private func start(from page: Int, after pause: Duration = .zero) -> Task<Void, Never> {
        loading?.cancel()
        if page == 1, let shown, shown.filter != filter {
            items = []
            total = nil
            isShowingStaleData = false
            self.shown = nil
        }
        isLoading = true
        error = nil
        // A task of its own: leaving the page must not cut the request off half way.
        let task = Task {
            if pause > .zero { try? await Task.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            await load(from: page)
        }
        loading = task
        return task
    }

    /// Whoever cancels this has started the next one, so a cancelled load leaves everything as it is.
    private func load(from first: Int) async {
        let choice = self.choice, copyName = self.copyName
        do {
            var found: [Item] = []
            var page = first, pages = first, total = 0
            repeat {
                let answer = try await fetch(page: page, perPage: choice.words.isEmpty ? 20 : 50, search: choice.words.isEmpty ? nil : choice.words)
                try Task.checkCancellation()
                found += choice.words.isEmpty ? answer.items : answer.items.filter { Self.contains(choice.words, in: searchableText($0)) }
                pages = answer.pages
                total = answer.total
                page += 1
                // A server that does not know the search sends everything, so several pages are looked through here.
            } while !choice.words.isEmpty && found.count < 8 && page <= pages && page < first + 10

            // Something posted in the meantime moves the rest on, and the next page then starts with what is here already.
            var seen = first == 1 ? [] : Set(items.map(\.id))
            let new = found.filter { seen.insert($0.id).inserted }
            items = first == 1 ? new : items + new
            self.total = total
            nextPage = page
            hasMore = page <= pages
            isShowingStaleData = false
            shown = choice
            if first == 1 {
                loadedAt = Date()
                savedAt = loadedAt
                if choice.filter.isEmpty, choice.words.isEmpty {
                    let folder = cacheFolder
                    Task.detached(priority: .utility) { MarketCache.write(new, name: copyName, in: folder) }
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error
            if first == 1 {
                // The words can also be looked up in the full list that is here already.
                let isUsable = shown?.filter == choice.filter && (shown == choice || shown?.words.isEmpty == true)
                if isUsable, !items.isEmpty { isShowingStaleData = true } else { showCopy(copyName, for: choice) }
            }
        }
        isLoading = false
    }

    // MARK: The copy on the phone

    private var copyName: String { "\(APIClient.countryCode)-\(kind)" }

    private func showCopy(_ name: String, for choice: Choice) {
        let copy = MarketCache.read(Item.self, name: name, in: cacheFolder)
        items = copy?.items.filter(fitsFilter) ?? []
        savedAt = copy?.savedAt
        isShowingStaleData = !visibleItems.isEmpty
        total = nil
        hasMore = false
        shown = choice
    }
}
