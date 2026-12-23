import SwiftUI

/// The author's own events in the order of the page: what is coming, then what is over.
struct MyEventsShelf: Equatable {
    let upcoming: [EventListing]
    let past: [EventListing]

    init(_ events: [EventListing], status: ListingStatus? = nil, now: Date = Date()) {
        let shown = events.filter { status == nil || $0.status == status }
        upcoming = shown.filter { !$0.isOver(now: now) }.sorted { ($0.startsAt ?? .distantFuture) < ($1.startsAt ?? .distantFuture) }
        past = shown.filter { $0.isOver(now: now) }.sorted { ($0.startsAt ?? .distantPast) > ($1.startsAt ?? .distantPast) }
    }

    var isEmpty: Bool { upcoming.isEmpty && past.isEmpty }
}

struct MyEventsView: View {
    var onEventsChanged: (() -> Void)?
    /// Set when the list was opened from the "create event" form: a new event then means going back to it.
    var onCreate: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sessionManager: SessionManager
    @State private var events: [EventListing]
    @State private var isLoading: Bool
    @State private var hasFailed = false
    @State private var status: ListingStatus?
    @State private var showCreate = false
    @State private var errorMessage: String?
    @State private var selectedEvent: EventListing?
    @State private var eventToEdit: EventListing?
    @State private var eventToDelete: EventListing?
    private let isSample: Bool

    /// `sample` shows these events and asks the server for nothing.
    init(onEventsChanged: (() -> Void)? = nil, onCreate: (() -> Void)? = nil, sample: [EventListing]? = nil) {
        self.onEventsChanged = onEventsChanged
        self.onCreate = onCreate
        isSample = sample != nil
        _events = State(initialValue: sample ?? [])
        _isLoading = State(initialValue: sample == nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    PostingHeader("events.my_events".localized, closeLabel: "common.close".localized, onClose: { dismiss() }) {
                        PostingCircleButton("plus", label: "events.create_title".localized, action: create)
                            .accessibilityIdentifier("events.mine.create")
                    }
                    content
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
            .refreshable { await loadEvents() }
            .background(JourneyPageBackground(isCalm: true))
            .toolbar(.hidden, for: .navigationBar)
            .task { await loadEvents() }
            .sheet(item: $selectedEvent) { event in
                EventDetailView(eventId: event.id, initialEvent: event)
                    .presentationDetents([.large])
            }
            .sheet(item: $eventToEdit) { event in
                EditEventView(event: event) { updated in
                    replaceEvent(updated)
                    onEventsChanged?()
                }
            }
            .sheet(isPresented: $showCreate) {
                CreateEventView(onCreated: {
                    onEventsChanged?()
                    Task { await loadEvents() }
                })
            }
            .alert("events.delete_title".localized, isPresented: .init(
                get: { eventToDelete != nil },
                set: { if !$0 { eventToDelete = nil } }
            )) {
                Button("common.cancel".localized, role: .cancel) { eventToDelete = nil }
                Button("common.delete".localized, role: .destructive) {
                    guard let eventToDelete else { return }
                    Task { await deleteEvent(eventToDelete) }
                }
            } message: {
                Text([eventToDelete?.title, "events.delete_message".localized].compactMap(\.self).joined(separator: "\n"))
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
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        if isLoading {
            PostedTicketsPlaceholder()
        } else if events.isEmpty, hasFailed {
            MascotEmptyState(
                title: "events.mine.failed".localized,
                actionTitle: "common.retry".localized,
                action: { Task { await loadEvents() } }
            )
        } else if events.isEmpty {
            MascotEmptyState(
                title: "events.empty_my_title".localized,
                subtitle: "events.empty_my_subtitle".localized,
                actionTitle: "events.create_title".localized,
                actionIdentifier: "events.mine.first",
                story: "events",
                action: create
            )
        } else {
            let shelf = MyEventsShelf(events, status: status)
            PostedStatusFilter(statuses: events.map(\.status), selected: $status)
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(shelf.upcoming) { event in
                    ticket(event, isLead: event.id == shelf.upcoming.first?.id)
                }
                if !shelf.past.isEmpty {
                    PostingLabel("events.mine.past".localized)
                        .padding(.horizontal, 4)
                        .padding(.top, shelf.upcoming.isEmpty ? 0 : 8)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(shelf.past) { event in ticket(event, isOver: true) }
                }
            }
        }
    }

    private func ticket(_ event: EventListing, isLead: Bool = false, isOver: Bool = false) -> some View {
        MyEventTicket(
            event: event,
            isLead: isLead,
            isOver: isOver,
            onOpen: { selectedEvent = event },
            onEdit: { eventToEdit = event },
            onDelete: { eventToDelete = event }
        )
        .transition(.scale(scale: 0.94).combined(with: .opacity))
    }

    // MARK: - Actions

    private func create() {
        if let onCreate { onCreate() } else { showCreate = true }
    }

    private func loadEvents() async {
        guard !isSample else { return }
        do {
            let loaded = try await APIClient.fetchMyEvents()
            hasFailed = false
            show(loaded)
        } catch where error is CancellationError || (error as? URLError)?.code == .cancelled {
            return
        } catch {
            hasFailed = true
            if (error as NSError).code == 401 {
                sessionManager.signOut()
                errorMessage = "auth.session_expired".localized
            } else if !events.isEmpty {
                // With nothing on the page yet, the page itself says so.
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }

    private func deleteEvent(_ event: EventListing) async {
        do {
            if !isSample { try await APIClient.deleteEvent(id: event.id) }
            show(events.filter { $0.id != event.id })
            eventToDelete = nil
            onEventsChanged?()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func replaceEvent(_ updated: EventListing) {
        show(events.map { $0.id == updated.id ? updated : $0 })
    }

    private func show(_ new: [EventListing]) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) {
            events = new
            if let status, !new.contains(where: { $0.status == status }) { self.status = nil }
        }
    }
}

// MARK: - Ticket

/// The poster from the "create event" form with what the author can do about it on the stub.
private struct MyEventTicket: View {
    let event: EventListing
    /// The next event gets the larger picture.
    let isLead: Bool
    let isOver: Bool
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        PostedTicket(
            title: event.title,
            place: [event.venueName?.nilIfBlank, event.city.nilIfBlank].compactMap(\.self).joined(separator: ", "),
            status: event.status,
            views: event.viewCount,
            rejectionReason: event.rejectionReason,
            isLead: isLead,
            isOver: isOver,
            identifier: ("events.mine", event.id),
            onOpen: onOpen,
            onEdit: onEdit,
            onDelete: onDelete
        ) {
            BundledPicture(name: EventCoverImage.fallbackName(for: event), size: .card)
        } stub: {
            EventTicketStub(
                timing: event.startsAt.map { EventTiming(start: $0, end: event.endsAt) },
                showsEnd: event.endsAt != nil,
                entry: EventDraft(event: event).entryText,
                isFree: event.isFree
            )
        }
    }
}
