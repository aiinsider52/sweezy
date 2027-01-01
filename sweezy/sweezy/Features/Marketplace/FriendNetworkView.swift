import PhotosUI
import SwiftUI
import UIKit

@MainActor final class FriendNetworkViewModel: ObservableObject {
  /// Swipe cards with likes and matches are switched off for now; the people catalog,
  /// events and friend requests stay. Flip back to bring the cards mode back.
  static let swipeCardsEnabled = false

  @Published var profiles: [SocialProfile] = []
  @Published var connections: [FriendConnection] = []
  @Published var events: [SocialEvent] = []
  @Published var myProfile: SocialProfile?
  @Published var loading = false
  @Published var error: String?
  @Published var loadErrors: [Int: String] = [:]
  @Published var query = ""
  @Published var interest: SocialInterest?
  @Published var canton: String?
  @Published var language: String?
  @Published var ageBand: String?
  @Published var residency: String?
  @Published var maxDistanceKM: Int?
  @Published var nearby = false
  @Published var searchMeta: SocialProfilePage?
  @Published var visitors: [SocialProfileVisitor] = []
  @Published var isShowingDemoProfiles = false
  @Published var swipeProfiles: [SocialProfile] = []
  @Published var swipeDeckMeta: SocialSwipeDeck?
  @Published var swipeBusy = false
  @Published var swipeNeedsPlus = false
  /// The last friend request hit the free weekly limit (HTTP 402): show the paywall, not an error.
  @Published var requestNeedsPlus = false
  @Published var lastPassedProfile: SocialProfile?
  var incoming: [FriendConnection] {
    connections.filter { $0.direction == "incoming" && $0.status == "pending" }
  }
  var friends: [FriendConnection] { connections.filter { $0.status == "accepted" } }
  private func friendResult<T>(_ operation: () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await operation()) }
    catch { return .failure(error) }
  }
  private func loadIssue(_ title: String, _ error: Error) -> String {
    let detail = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    return detail.isEmpty ? title : "\(title) \(detail)"
  }
  private var pendingLoad = false
  private var pendingReload = false
  func load() async {
    guard !loading else { pendingLoad = true; return }
    loading = true
    await performLoad()
    loading = false
    await runPendingRequest()
  }
  func reload() async {
    guard !loading else { pendingReload = true; return }
    loading = true
    await performReload()
    loading = false
    await runPendingRequest()
  }
  /// A filter change or refresh requested mid-load runs after the current request instead of being dropped.
  private func runPendingRequest() async {
    if pendingLoad {
      pendingLoad = false
      pendingReload = false
      await load()
    } else if pendingReload {
      pendingReload = false
      await reload()
    }
  }
  private func performLoad() async {
    async let p = friendResult { try await FriendsAPI.profiles(query: self.query, canton: self.canton, interest: self.interest) }
    async let c = friendResult { try await FriendsAPI.connections() }
    async let e = friendResult { try await FriendsAPI.events(canton: self.canton) }
    async let m = friendResult { try await self.own() }
    async let s = friendResult { () -> SocialSwipeDeck? in
      guard Self.swipeCardsEnabled else { return nil }
      return try await FriendsAPI.swipeDeck(canton: self.canton, interest: self.interest)
    }
    let values = await (p, c, e, m, s)
    var failures: [Int: String] = [:]
    switch values.0 { case .success(let page): profiles = page.items; searchMeta = page; case .failure(let issue): failures[0] = loadIssue("Не вдалося завантажити людей.".localized, issue) }
    switch values.1 { case .success(let value): connections = value; case .failure(let issue): failures[2] = loadIssue("Не вдалося завантажити зв’язки.".localized, issue) }
    switch values.2 { case .success(let value): events = value; case .failure(let issue): failures[1] = loadIssue("Не вдалося завантажити події.".localized, issue) }
    switch values.3 { case .success(let value): myProfile = value; case .failure(let issue): failures[3] = loadIssue("Не вдалося завантажити твій Social Passport.".localized, issue) }
    switch values.4 {
    case .success(let value):
      if let value { swipeProfiles = value.items; swipeDeckMeta = value }
    case .failure(let issue):
      if myProfile?.moderationStatus == "approved" {
        failures[0] = loadIssue("Не вдалося завантажити картки знайомств.".localized, issue)
      }
    }
    loadErrors = failures
    #if DEBUG
    if profiles.isEmpty { applyDemoProfiles() }
    #endif
  }
  private func performReload() async {
    #if DEBUG
    if isShowingDemoProfiles { applyDemoProfiles(); return }
    #endif
    async let page = friendResult {
      try await FriendsAPI.profiles(
        query: self.query, canton: self.canton, interest: self.interest,
        language: self.language, ageBand: self.ageBand, residency: self.residency,
        maxDistanceKM: self.maxDistanceKM, nearby: self.nearby)
    }
    async let eventPage = friendResult { try await FriendsAPI.events(canton: self.canton) }
    async let deck = friendResult { () -> SocialSwipeDeck? in
      guard Self.swipeCardsEnabled else { return nil }
      return try await FriendsAPI.swipeDeck(
        canton: self.canton, interest: self.interest, language: self.language, nearby: self.nearby)
    }
    let values = await (page, eventPage, deck)
    var failures = loadErrors
    switch values.0 { case .success(let value): profiles = value.items; searchMeta = value; failures[0] = nil; case .failure(let issue): failures[0] = loadIssue("Не вдалося оновити людей.".localized, issue) }
    switch values.1 { case .success(let value): events = value; failures[1] = nil; case .failure(let issue): failures[1] = loadIssue("Не вдалося оновити події.".localized, issue) }
    switch values.2 { case .success(let value): if let value { swipeProfiles = value.items; swipeDeckMeta = value }; case .failure(let issue): failures[0] = loadIssue("Не вдалося оновити картки знайомств.".localized, issue) }
    loadErrors = failures
    #if DEBUG
    if !failures.isEmpty || profiles.isEmpty { applyDemoProfiles() }
    #endif
  }
  func own() async throws -> SocialProfile? {
    do { return try await FriendsAPI.myProfile() } catch  where (error as NSError).code == 404 {
      return nil
    }
  }
  func save(_ d: SocialProfileDraft) async -> Bool {
    error = nil
    do {
      myProfile = try await FriendsAPI.save(d)
      await load()
      return true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }
  func connect(_ p: SocialProfile, message: String, eventID: String? = nil) async -> Bool {
    do {
      let c = try await FriendsAPI.connect(
        p.id, message: message.isEmpty ? nil : message, eventID: eventID)
      connections.insert(c, at: 0)
      requestNeedsPlus = false
      return true
    } catch {
      if (error as NSError).code == 402 {
        requestNeedsPlus = true
        await SubscriptionManager.shared.refreshEntitlements()
      } else {
        self.error = error.localizedDescription
      }
      return false
    }
  }
  func decide(_ c: FriendConnection, accept: Bool) async -> FriendConnection? {
    do {
      let x = try await FriendsAPI.decide(c.id, accept: accept)
      if let i = connections.firstIndex(where: { $0.id == x.id }) { connections[i] = x }
      return x
    } catch {
      self.error = error.localizedDescription
      return nil
    }
  }
  func attend(_ e: SocialEvent) async {
    do {
      _ = try await FriendsAPI.attend(e.id, status: e.myStatus == "going" ? "interested" : "going")
      await reload()
    } catch { self.error = error.localizedDescription }
  }
  func boost() async -> Bool {
    do {
      myProfile = try await FriendsAPI.boostProfile()
      return true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }
  func loadVisitors() async {
    do { visitors = try await FriendsAPI.visitors() }
    catch { self.error = error.localizedDescription }
  }
  func swipe(_ profile: SocialProfile, decision: String) async -> SocialSwipeResult? {
    guard !swipeBusy else { return nil }
    swipeBusy = true
    swipeNeedsPlus = false
    let originalIndex = swipeProfiles.firstIndex(where: { $0.id == profile.id }) ?? 0
    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
      swipeProfiles.removeAll { $0.id == profile.id }
    }
    defer { swipeBusy = false }
    #if DEBUG
    if profile.id.hasPrefix("preview-") {
      if decision == "pass" { lastPassedProfile = profile }
      return SocialSwipeResult(
        targetID: profile.id, decision: decision, isMatch: false,
        connectionID: nil, conversationID: nil, likesRemaining: swipeDeckMeta?.likesRemaining)
    }
    #endif
    do {
      let result = try await FriendsAPI.swipe(profile.id, decision: decision)
      if decision == "pass" { lastPassedProfile = profile } else { lastPassedProfile = nil }
      if let remaining = result.likesRemaining, let meta = swipeDeckMeta {
        swipeDeckMeta = SocialSwipeDeck(
          items: swipeProfiles, likesRemaining: remaining, weeklyLimit: meta.weeklyLimit,
          isPremium: meta.isPremium, resetAt: meta.resetAt)
      }
      if result.isMatch {
        connections = (try? await FriendsAPI.connections()) ?? connections
      }
      await refillSwipeDeckIfNeeded()
      return result
    } catch {
      withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
        swipeProfiles.insert(profile, at: min(originalIndex, swipeProfiles.count))
      }
      swipeNeedsPlus = (error as NSError).code == 402
      self.error = error.localizedDescription
      return nil
    }
  }
  func undoLastPass() async {
    guard let profile = lastPassedProfile, !swipeBusy else { return }
    swipeBusy = true
    defer { swipeBusy = false }
    #if DEBUG
    if profile.id.hasPrefix("preview-") {
      swipeProfiles.insert(profile, at: 0)
      lastPassedProfile = nil
      return
    }
    #endif
    do {
      try await FriendsAPI.undoPass(profile.id)
      withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
        swipeProfiles.insert(profile, at: 0)
      }
      lastPassedProfile = nil
    } catch { self.error = error.localizedDescription }
  }
  private func refillSwipeDeckIfNeeded() async {
    guard swipeProfiles.count <= 4 else { return }
    guard let deck = try? await FriendsAPI.swipeDeck(
      canton: canton, interest: interest, language: language, nearby: nearby) else { return }
    let known = Set(swipeProfiles.map(\.id))
    swipeProfiles.append(contentsOf: deck.items.filter { !known.contains($0.id) })
    swipeDeckMeta = SocialSwipeDeck(
      items: swipeProfiles, likesRemaining: deck.likesRemaining, weeklyLimit: deck.weeklyLimit,
      isPremium: deck.isPremium, resetAt: deck.resetAt)
  }
  #if DEBUG
  func applyDemoProfiles() {
    let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    profiles = SocialFriendPreviewFixtures.profiles.filter { profile in
      let matchesQuery = normalizedQuery.isEmpty || [profile.displayName, profile.city, profile.bio]
        .joined(separator: " ").lowercased().contains(normalizedQuery)
      let matchesCanton = canton == nil || profile.canton == canton
      let matchesInterest = interest.map { profile.interests.contains($0) } ?? true
      return matchesQuery && matchesCanton && matchesInterest
    }
    searchMeta = SocialProfilePage(
      items: profiles, total: profiles.count, page: 1, perPage: 40, pages: 1,
      isLimited: false, visibleLimit: nil, advancedFiltersAvailable: true,
      requestsRemaining: 5)
    swipeProfiles = profiles
    if events.isEmpty { events = SocialFriendPreviewFixtures.events }
    swipeDeckMeta = SocialSwipeDeck(
      items: profiles, likesRemaining: 15, weeklyLimit: 15, isPremium: false,
      resetAt: Calendar.current.date(byAdding: .day, value: 7, to: Date()))
    isShowingDemoProfiles = true
  }
  #endif
}

private struct FriendSwipeDeck: View {
  private struct CardLayer: Identifiable {
    let index: Int
    let profile: SocialProfile
    var id: String { profile.id }
  }

  let profiles: [SocialProfile]
  let cardHeight: CGFloat
  let busy: Bool
  let canUndo: Bool
  let onDecision: (SocialProfile, String) -> Void
  let onUndo: () -> Void
  let onDetails: (SocialProfile) -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var dragOffset: CGSize = .zero
  @State private var committing = false
  /// Flips once the drag passes the commit distance, so the card "arms" with a tick under the finger.
  @State private var armed = false

  private var topProfile: SocialProfile? { profiles.first }
  private var cardLayers: [CardLayer] {
    Array(profiles.prefix(3).enumerated())
      .map { CardLayer(index: $0.offset, profile: $0.element) }
      .reversed()
  }

  var body: some View {
    VStack(spacing: 6) {
      cardStack
      actionControls
    }
  }

  private var cardStack: some View {
    ZStack {
      ForEach(cardLayers) { layer in
        swipeCard(layer)
      }
    }
    .frame(height: cardHeight + 20)
    .sensoryFeedback(.impact(weight: .light), trigger: armed) { _, armed in armed }
  }

  /// 0…1 as the top card travels toward the commit distance.
  private var dragProgress: CGFloat { min(1, abs(dragOffset.width) / 105) }

  private func swipeCard(_ layer: CardLayer) -> some View {
    let isTop = layer.index == 0
    let profile = layer.profile
    return FriendSwipeCard(
      profile: profile,
      dragProgress: isTop ? min(1, abs(dragOffset.width) / 120) : 0,
      direction: isTop ? dragOffset.width : 0)
      .frame(maxWidth: .infinity)
      .frame(height: cardHeight)
      .scaleEffect(
        isTop
          ? 0.985
          : 0.98 - CGFloat(layer.index) * 0.014 + (layer.index == 1 ? dragProgress * 0.012 : 0))
      .offset(
        x: isTop ? dragOffset.width : -CGFloat(layer.index) * 7,
        y: isTop ? 4 + dragOffset.height * 0.12 : 5 + CGFloat(layer.index) * 7)
      .rotationEffect(
        .degrees(
          isTop
            ? Double(dragOffset.width / 36)
            : layer.index == 1 ? -0.9 : -1.6))
      .zIndex(Double(3 - layer.index))
      .shadow(color: .black.opacity(isTop ? 0.32 : 0.18), radius: 18, y: 10)
      .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
      .onTapGesture { if isTop && !committing { onDetails(profile) } }
      .gesture(swipeGesture, including: isTop ? .all : .none)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isButton)
      .accessibilityIdentifier("friends.profile.\(profile.id)")
      .accessibilityLabel(accessibilityLabel(profile))
      .accessibilityHint("Свайп праворуч — Like, ліворуч — пропустити".localized)
      .accessibilityAction(named: "friends.action.like".localized) { commit(profile, decision: "like") }
      .accessibilityAction(named: "Пропустити".localized) { commit(profile, decision: "pass") }
      .accessibilityAction(named: "Відкрити профіль".localized) { onDetails(profile) }
  }

  private var actionControls: some View {
    HStack(spacing: 18) {
      actionButton(
        icon: "xmark", size: 60, enabled: topProfile != nil && !busy,
        identifier: "friends.swipe.pass"
      ) {
        if let topProfile { commit(topProfile, decision: "pass") }
      }
      .accessibilityLabel("friends.swipe.pass".localized)
      if canUndo {
        actionButton(
          icon: "arrow.uturn.backward", size: 44, enabled: !busy,
          identifier: "friends.swipe.undo", action: onUndo)
          .transition(.scale.combined(with: .opacity))
      }
      actionButton(
        icon: "info", size: 44, enabled: topProfile != nil && !busy,
        identifier: "friends.swipe.details"
      ) {
        if let topProfile { onDetails(topProfile) }
      }
      actionButton(
        icon: "heart.fill", size: 68, primary: true, enabled: topProfile != nil && !busy,
        identifier: "friends.swipe.like"
      ) {
        if let topProfile { commit(topProfile, decision: "like") }
      }
      .accessibilityLabel("friends.swipe.like".localized)
    }
    .frame(maxWidth: .infinity)
    .frame(height: 72)
    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: canUndo)
  }

  private var swipeGesture: some Gesture {
    DragGesture(minimumDistance: 10, coordinateSpace: .local)
      .onChanged { value in
        guard !busy, !committing else { return }
        guard abs(value.translation.width) > abs(value.translation.height) * 0.72 else { return }
        dragOffset = CGSize(width: value.translation.width, height: value.translation.height)
        armed = abs(value.translation.width) >= 105
      }
      .onEnded { value in
        guard let topProfile, !busy, !committing else { resetDrag(); return }
        let projected = value.predictedEndTranslation.width
        let effective = abs(projected) > abs(value.translation.width) ? projected : value.translation.width
        if abs(effective) >= 105 {
          commit(topProfile, decision: effective > 0 ? "like" : "pass")
        } else {
          resetDrag()
        }
      }
  }

  private func commit(_ profile: SocialProfile, decision: String) {
    guard !busy, !committing, profile.id == topProfile?.id else { return }
    committing = true
    armed = false
    UIImpactFeedbackGenerator(style: decision == "like" ? .medium : .light).impactOccurred()
    let destination: CGFloat = decision == "like" ? 620 : -620
    withAnimation(reduceMotion ? nil : .easeIn(duration: 0.18)) {
      dragOffset = CGSize(width: destination, height: 18)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0 : 0.16)) {
      onDecision(profile, decision)
      var transaction = Transaction()
      transaction.disablesAnimations = true
      withTransaction(transaction) { dragOffset = .zero }
      committing = false
    }
  }

  private func resetDrag() {
    armed = false
    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.76)) {
      dragOffset = .zero
    }
  }

  private func actionButton(
    icon: String, size: CGFloat, primary: Bool = false, enabled: Bool,
    identifier: String? = nil,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: icon)
        .font(.system(size: size * 0.31, weight: .bold))
        .foregroundColor(primary ? .black : JourneyVisual.primaryText.opacity(enabled ? 0.9 : 0.28))
        .frame(width: size, height: size)
        .background(primary ? JourneyVisual.lime : Theme.Colors.card)
        .clipShape(Circle())
        .overlay(Circle().stroke(primary ? JourneyVisual.accentStrong.opacity(0.35) : JourneyVisual.softBorder))
        .shadow(color: primary ? JourneyVisual.lime.opacity(0.45) : .black.opacity(0.08), radius: primary ? 16 : 8, y: 5)
    }
    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.9, hapticStyle: .soft))
    .disabled(!enabled)
    .opacity(enabled ? 1 : 0.45)
    .accessibilityIdentifier(identifier ?? "")
  }

  private func accessibilityLabel(_ profile: SocialProfile) -> String {
    let distance = profile.distanceKM.map { ", %@ кілометрів".localized(with: "\($0)") } ?? ""
    return "%@, %@, %@, %@ відсотків збігу%@. %@".localized(with: "\(profile.displayName)", "\(profile.city)", "\(profile.canton)", "\(profile.matchScore)", "\(distance)", "\(profile.bio)")
  }
}

private struct FriendSwipeCard: View {
  let profile: SocialProfile
  let dragProgress: CGFloat
  let direction: CGFloat

  private let lime = JourneyVisual.lime

  var body: some View {
    ZStack {
      // Overlay keeps scaledToFill photos from growing the card past its frame,
      // which pushed the location, match score, bio and interests out of view.
      Color.clear
        .overlay { profileImage }
        .cropped()
      LinearGradient(
        colors: [.black.opacity(0.04), .clear, .black.opacity(0.15), .black.opacity(0.98)],
        startPoint: .top, endPoint: .bottom)
      VStack(alignment: .leading, spacing: 0) {
        locationBadge
        Spacer()
        if profile.residencyStage == "newcomer" {
          Label("НОВИЙ У ШВЕЙЦАРІЇ".localized, systemImage: "sparkles")
            .font(.system(size: 10, weight: .black)).tracking(1.1)
            .foregroundColor(.black).padding(.horizontal, 10).padding(.vertical, 7)
            .background(lime).clipShape(Capsule())
            .padding(.bottom, 10)
        }
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(profile.displayName)
            .font(.system(size: 30, weight: .bold, design: .default))
            .tracking(-0.4)
            .foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.72)
          if let ageBand = profile.ageBand, !ageBand.isEmpty {
            Text(ageBand.replacingOccurrences(of: "-", with: "–"))
              .font(.system(size: 20, weight: .medium)).foregroundColor(.white.opacity(0.82))
          }
          if profile.isVerified {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 18)).foregroundColor(lime)
          }
        }
        Text(profile.bio)
          .font(.system(size: 15, weight: .medium)).foregroundColor(.white.opacity(0.82))
          .lineLimit(2).fixedSize(horizontal: false, vertical: true)
          .padding(.top, 6)
        HStack(spacing: 6) {
          ForEach(Array(profile.sharedInterests.prefix(3))) { interest in
            Label(interest.title, systemImage: interest.icon)
              .font(.system(size: 12, weight: .bold)).foregroundColor(.black)
              .lineLimit(1).minimumScaleFactor(0.72)
              .padding(.horizontal, 10).frame(height: 30)
              .background(lime.opacity(0.92), in: Capsule())
          }
        }
        .padding(.top, 12)
      }
      .padding(18)

      VStack {
        HStack(alignment: .top) {
          Spacer()
          verticalMatchScore.padding(.top, 18).padding(.trailing, 18)
        }
        Spacer()
      }

      if dragProgress > 0.08 {
        swipeStamp
          .opacity(Double(dragProgress))
          .scaleEffect(0.86 + dragProgress * 0.14)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
    .overlay { cardBorder }
    .shadow(color: decisionTint.opacity(Double(dragProgress) * 0.55), radius: 22)
  }

  /// Resting hairline plus a decision-coloured edge that grows with the drag.
  private var cardBorder: some View {
    let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
    return ZStack {
      shape.stroke(Color.white.opacity(0.14), lineWidth: 1)
      shape.stroke(decisionTint.opacity(Double(dragProgress)), lineWidth: 1 + dragProgress * 2)
    }
  }

  /// Lime while liking, coral while passing; transparent at rest.
  private var decisionTint: Color {
    direction == 0 ? .clear : (direction > 0 ? lime : JourneyVisual.coral)
  }

  @ViewBuilder private var profileImage: some View {
    if let previewImageName {
      Image(previewImageName).resizable().scaledToFill()
    } else if let raw = profile.avatarURL, let url = APIClient.resolveMediaURL(raw) {
      CachedAsyncImage(url: url) { fallback }
    } else {
      fallback
    }
  }

  private var previewImageName: String? {
    switch profile.id {
    case "preview-anna": return "friend-preview-anna"
    case "preview-dmytro": return "friend-preview-dmytro"
    case "preview-sofia": return "friend-preview-sofia"
    default: return nil
    }
  }

  private var fallback: some View {
    ZStack {
      LinearGradient(
        colors: [Color(red: 0.04, green: 0.15, blue: 0.11), Color(red: 0.01, green: 0.025, blue: 0.022)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
      Circle().stroke(lime.opacity(0.12), lineWidth: 1).frame(width: 330, height: 330).offset(x: 110, y: -160)
      Circle().stroke(Color.white.opacity(0.08), lineWidth: 1).frame(width: 210, height: 210).offset(x: 90, y: -150)
      Text(profile.initials)
        .font(.system(size: 102, weight: .black, design: .default))
        .foregroundStyle(LinearGradient(colors: [lime, Color.white.opacity(0.7)], startPoint: .top, endPoint: .bottom))
        .offset(y: -55)
    }
  }

  private var locationBadge: some View {
    HStack(spacing: 6) {
      Image(systemName: "mappin.and.ellipse")
      Text("\(profile.city) · \(profile.canton)")
      if let distance = profile.distanceKM { Text("· %@ км".localized(with: "\(distance)")) }
    }
    .font(.system(size: 12, weight: .bold)).foregroundColor(JourneyVisual.primaryText)
    .padding(.horizontal, 11).frame(height: 30)
    .background(Theme.Colors.card.opacity(0.92), in: Capsule())
  }

  private var verticalMatchScore: some View {
    HStack(spacing: 4) {
      Image(systemName: "sparkle")
        .font(.system(size: 10, weight: .black))
      Text("\(profile.matchScore)%")
        .font(.system(size: 14, weight: .black))
      Text("friends.match.label".localized)
        .font(.system(size: 11, weight: .bold))
        .opacity(0.7)
    }
    .foregroundColor(.black)
    .padding(.horizontal, 11)
    .frame(height: 30)
    .background(lime, in: Capsule())
    .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
    .accessibilityHidden(true)
  }

  private var swipeStamp: some View {
    VStack {
      HStack {
        if direction > 0 { Spacer() }
        Text(direction > 0 ? "ЦІКАВО".localized : "ДАЛІ".localized)
          .font(.system(size: 25, weight: .black, design: .default)).tracking(1.1)
          .foregroundColor(direction > 0 ? .black : .white)
          .padding(.horizontal, 18).padding(.vertical, 10)
          .background(direction > 0 ? lime : Color.black.opacity(0.72))
          .clipShape(RoundedRectangle(cornerRadius: 13))
          .overlay(RoundedRectangle(cornerRadius: 13).stroke(direction > 0 ? lime : .white, lineWidth: 2))
        if direction <= 0 { Spacer() }
      }
      Spacer()
    }
    .padding(24)
  }
}

private struct FriendMatchCelebration: View {
  var ownProfile: SocialProfile? = nil
  let profile: SocialProfile
  let canOpenChat: Bool
  let close: () -> Void
  let openChat: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var appeared = false
  @State private var confetti = 0

  var body: some View {
    ZStack {
      JourneyPageBackground()
      ScrollView {
      VStack(spacing: 18) {
        // The two avatars slide together, then the spark pops between them.
        HStack(spacing: -12) {
          if let ownProfile {
            FriendMatchAvatar(profile: ownProfile)
              .frame(width: 112, height: 112).clipShape(Circle())
              .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 2))
              .offset(x: appeared || reduceMotion ? 0 : -80)
          }
          FriendMatchAvatar(profile: profile)
            .frame(width: 112, height: 112).clipShape(Circle())
            .overlay(Circle().stroke(JourneyVisual.lime, lineWidth: 2))
            .offset(x: appeared || reduceMotion ? 0 : 80)
        }
        .overlay(alignment: .bottom) {
          Image(systemName: "sparkles")
            .font(.system(size: 18, weight: .bold))
            .foregroundColor(.black)
            .frame(width: 42, height: 42)
            .background(JourneyVisual.lime)
            .clipShape(Circle())
            .overlay(Circle().stroke(JourneyVisual.pageBackground, lineWidth: 3))
            .offset(y: 14)
            .scaleEffect(appeared || reduceMotion ? 1 : 0.2)
            .opacity(appeared || reduceMotion ? 1 : 0)
        }
        .padding(.top, 28)
        .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.66), value: appeared)

        SocialCompanion(pose: .celebrate, size: 176)
          .padding(.top, 10)
        VStack(spacing: 10) {
          Text("ВЗАЄМНИЙ ВИБІР".localized).font(.caption.bold()).tracking(2.2).foregroundColor(Theme.Colors.textPrimary)
          Text("Ви знайшли\nодне одного".localized)
            .font(.system(size: 31, weight: .bold, design: .default)).foregroundColor(JourneyVisual.primaryText)
            .multilineTextAlignment(.center).lineSpacing(1)
          Text("Ти та %@ обрали Like. Контакти залишаються приватними — почніть з чату Sweezy.".localized(with: "\(profile.displayName)"))
            .font(.subheadline).foregroundColor(JourneyVisual.secondaryText).multilineTextAlignment(.center)
            .padding(.horizontal, 26)
        }
        Spacer()
        if canOpenChat {
          Button(action: openChat) {
            HStack {
              Image(systemName: "message.fill")
              Text("friends.write_to".localized(with: profile.displayName.split(separator: " ").first.map(String.init) ?? ""))
              Spacer()
              Image(systemName: "arrow.right")
            }
            .font(.headline).foregroundColor(.black).padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 58).background(JourneyVisual.lime)
            .clipShape(RoundedRectangle(cornerRadius: 19))
          }
        }
        Button("Продовжити знайомства".localized, action: close)
          .font(.subheadline.bold()).foregroundColor(JourneyVisual.secondaryText).frame(minHeight: 48)
      }
      .padding(.horizontal, 22).padding(.bottom, 22)
      }
    }
    .overlay {
      ConfettiBurst(trigger: confetti)
    }
    .task {
      withAnimation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.68)) { appeared = true }
      UINotificationFeedbackGenerator().notificationOccurred(.success)
      try? await Task.sleep(for: .milliseconds(260))
      confetti += 1
    }
  }
}

private struct FriendMatchAvatar: View {
  let profile: SocialProfile
  var body: some View {
    Group {
      if let raw = profile.avatarURL, let url = APIClient.resolveMediaURL(raw) {
        CachedAsyncImage(url: url) { fallback }
      } else { fallback }
    }
  }
  private var fallback: some View {
    ZStack {
      LinearGradient(colors: [JourneyVisual.lime, Color(red: 0.14, green: 0.64, blue: 0.48)], startPoint: .topLeading, endPoint: .bottomTrailing)
      Text(profile.initials).font(.system(size: 48, weight: .black, design: .default)).foregroundColor(.black)
    }
  }
}

private struct SocialMatchPresentation: Identifiable {
  let profile: SocialProfile
  let conversationID: String?
  var id: String { profile.id }
}

struct FriendNetworkView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @EnvironmentObject private var appContainer: AppContainer
  @EnvironmentObject private var lockManager: AppLockManager
  @EnvironmentObject private var sessionManager: SessionManager
  let showsDismissButton: Bool
  @StateObject private var vm = FriendNetworkViewModel()
  @State private var tab = 0
  @State private var editor = false
  @State private var selected: SocialProfile?
  @State private var event: SocialEvent?
  @State private var conversation: ChatConversation?
  @State private var filters = false
  @State private var paywall = false
  @State private var eventChat: SocialEvent?
  @State private var showVisitors = false
  @State private var showAuth = false
  @State private var showsDemoCatalog = false
  @State private var showPeopleCatalog = false
  @State private var activeMatch: SocialMatchPresentation?
  @AppStorage("friends.invisibleBrowsing") private var invisibleBrowsing = false
  @StateObject private var subscription = SubscriptionManager.shared
  private let limeAccent = JourneyVisual.lime
  private let forest = Theme.Colors.card
  private let mintGlow = Color(red: 0.63, green: 0.93, blue: 0.62)

  init(showsDismissButton: Bool = true) {
    self.showsDismissButton = showsDismissButton
  }

  var body: some View {
    Group {
      if sessionManager.isAuthenticated || isUITestPreview || showsDemoCatalog {
        friendsContent
      } else {
        accessGate
      }
    }
    .toolbar(.hidden, for: .navigationBar)
    .sheet(isPresented: $showAuth) {
      AuthEntryView(showsCloseButton: true) { showAuth = false }
        .environmentObject(appContainer)
        .environmentObject(lockManager)
        .environmentObject(sessionManager)
    }
    .onChange(of: sessionManager.isAuthenticated) { _, authenticated in
      if authenticated {
        showAuth = false
        showsDemoCatalog = false
        Task { await vm.load() }
      }
    }
    .interactiveSwipeBackEnabled {
      if showsDismissButton { dismiss() }
    }
  }
  private var friendsContent: some View {
    GeometryReader { geometry in
      ZStack(alignment: .top) {
        JourneyPageBackground()
        // Header stays pinned: tabs keep one position on every tab and content never scrolls under the status bar.
        VStack(spacing: 0) {
        peopleTopBar
          .journeyEntrance(delay: 0.02, distance: 8)
        tabs
          .journeyEntrance(delay: 0.06, distance: 8)
        ScrollView(showsIndicators: false) {
          LazyVStack(spacing: 0) {
            if let loadError = vm.loadErrors[tab] {
              networkIssue(message: loadError)
                .padding(.horizontal, 20)
                .padding(.top, 14)
            }
            if let actionError = vm.error {
              actionIssue(message: actionError)
                .padding(.horizontal, 20)
                .padding(.top, 10)
            }
            Group {
              switch tab {
              case 1: events
              case 2: connections
              case 3: profile
              default: discover(screenHeight: geometry.size.height)
              }
            }.padding(.top, 12)
          }
          .frame(width: geometry.size.width)
          .padding(.bottom, showsDismissButton ? 44 : 124)
        }
        .frame(width: geometry.size.width)
        .refreshable { await vm.load() }
        }
      }
      .frame(width: geometry.size.width, height: geometry.size.height)
    }
    .task {
      if isProfileUITestPreview { tab = 3 }
      if isEditorUITestPreview {
        tab = 3
        editor = true
      }
      if isPeopleCatalogPreview || showsDemoCatalog {
        loadPeopleCatalogPreview()
      } else if !isUITestPreview && sessionManager.isAuthenticated {
        await vm.load()
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("friends.screen")
    .fullScreenCover(item: $selected) {
      FriendProfileDetail(profile: $0, vm: vm, conversation: $conversation).environmentObject(
        appContainer)
    }
    .fullScreenCover(item: $conversation) {
      ChatConversationView(conversation: $0).environmentObject(appContainer)
    }
    .fullScreenCover(isPresented: $editor) { FriendProfileEditor(profile: vm.myProfile, vm: vm) }
    .sheet(isPresented: $filters) { FriendSearchFilters(vm: vm, showPaywall: $paywall) }
    .fullScreenCover(isPresented: $paywall) { SubscriptionView(source: .people) }
    .sheet(item: $eventChat) { SocialEventChatView(event: $0, friends: vm.friends, vm: vm) }
    .sheet(item: $event) { EventDetailView(eventId: $0.id) }
    .sheet(isPresented: $showVisitors) { FriendVisitorsView(visitors: vm.visitors) }
    .fullScreenCover(item: $activeMatch) { match in
      FriendMatchCelebration(ownProfile: vm.myProfile, profile: match.profile, canOpenChat: match.conversationID != nil) {
        activeMatch = nil
      } openChat: {
        guard let id = match.conversationID else { activeMatch = nil; return }
        Task {
          conversation = try? await ChatAPI.conversation(id: id)
          activeMatch = nil
        }
      }
    }
  }
  private var accessGate: some View {
    GeometryReader { geometry in
      ZStack {
        JourneyPageBackground()
        ScrollView(showsIndicators: false) {
          VStack(alignment: .leading, spacing: 18) {
            if showsDismissButton {
              Button { dismiss() } label: {
                Image(systemName: "xmark")
                  .font(.title3.bold()).foregroundColor(JourneyVisual.primaryText)
                  .frame(width: 48, height: 48)
                  .background(Theme.Colors.card).clipShape(Circle())
                  .overlay(Circle().stroke(JourneyVisual.softBorder))
              }
              .accessibilityLabel("Закрити".localized)
            }
            HStack(spacing: 8) {
              Circle().fill(JourneyVisual.lime).frame(width: 8, height: 8)
              Text("SWEEZY")
                .font(.system(size: 12, weight: .bold)).tracking(1.5)
                .foregroundColor(JourneyVisual.primaryText)
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(Theme.Colors.card).clipShape(Capsule())
            .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))

            // One scene of neighbours meeting at a park café: what this tab is for.
            StoryScene(name: "find-people", height: 210, cornerRadius: 22)
              .padding(.bottom, 6)
            Text("Знайди своїх\nу Швейцарії".localized)
              .font(.system(size: 28, weight: .bold, design: .default))
              .foregroundColor(JourneyVisual.primaryText)
              .lineSpacing(2)
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("friends.accessGate.title")
            Text("Увійди, щоб створити social passport, надсилати заявки та спілкуватися без публікації контактів.".localized)
              .font(Theme.Typography.callout.weight(.medium))
              .foregroundColor(JourneyVisual.secondaryText)
              .lineSpacing(3)
              .fixedSize(horizontal: false, vertical: true)
            Button { showAuth = true } label: {
              Text("Увійти та продовжити".localized)
                .font(Theme.Typography.headline).foregroundColor(.black)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(limeAccent).clipShape(RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98))
            .accessibilityIdentifier("friends.accessGate.signIn")
            #if DEBUG
            Button {
              showsDemoCatalog = true
              loadPeopleCatalogPreview()
            } label: {
              Text("Переглянути демо-профілі".localized)
                .font(.subheadline.bold()).foregroundColor(JourneyVisual.primaryText)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Theme.Colors.card).clipShape(RoundedRectangle(cornerRadius: 17))
                .overlay(RoundedRectangle(cornerRadius: 17).stroke(JourneyVisual.softBorder))
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98))
            .accessibilityIdentifier("friends.accessGate.demo")
            #endif
          }
          .frame(maxWidth: Theme.Layout.regularContentMaxWidth, alignment: .leading)
          .padding(.bottom, showsDismissButton ? 24 : 120)
          .padding(.horizontal, Theme.Layout.horizontalPadding(for: geometry.size.width))
          .padding(.vertical, 12)
          .frame(maxWidth: .infinity)
        }
      }
      .frame(width: geometry.size.width, height: geometry.size.height)
      .accessibilityIdentifier("friends.accessGate.screen")
    }
  }
  private func networkIssue(message: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: "wifi.exclamationmark").foregroundColor(JourneyVisual.accentStrong)
      Text(message).font(.footnote.weight(.medium)).foregroundColor(JourneyVisual.secondaryText)
      Spacer(minLength: 8)
      Button("common.retry".localized) { Task { await vm.load() } }
        .font(.footnote.bold()).foregroundColor(.black)
        .padding(.horizontal, 14)
        .frame(minHeight: Theme.Layout.minimumTouchTarget)
        .background(limeAccent).clipShape(Capsule())
    }
    .padding(12).background(JourneyVisual.elevatedSurface)
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
  }
  private func actionIssue(message: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: "exclamationmark.triangle.fill").foregroundColor(JourneyVisual.accentStrong)
      Text(message).font(.footnote.weight(.medium)).foregroundColor(JourneyVisual.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 8)
      Button { vm.error = nil } label: {
        Image(systemName: "xmark").font(.footnote.bold()).foregroundColor(JourneyVisual.secondaryText)
          .frame(width: Theme.Layout.minimumTouchTarget, height: Theme.Layout.minimumTouchTarget)
          .background(JourneyVisual.softSurface).clipShape(Circle())
      }
      .accessibilityLabel("Закрити повідомлення".localized)
    }
    .padding(12).background(JourneyVisual.elevatedSurface)
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
  }
  private var peopleTopBar: some View {
    HStack(spacing: 12) {
      if showsDismissButton {
        Button { dismiss() } label: {
          Image(systemName: "chevron.left")
            .font(.subheadline.bold())
            .foregroundColor(JourneyVisual.primaryText)
            .frame(width: Theme.Layout.minimumTouchTarget, height: Theme.Layout.minimumTouchTarget)
            .background(Theme.Colors.card)
            .clipShape(Circle())
            .overlay(Circle().stroke(JourneyVisual.softBorder))
        }
        .accessibilityLabel("Назад".localized)
      }
      Text("journey.tab.people".localized)
        .font(.system(size: 30, weight: .bold))
        .tracking(-0.4)
        .foregroundColor(JourneyVisual.primaryText)
        .accessibilityIdentifier("friends.people.title")
        .accessibilityHint("friends.header.subtitle".localized)
      Spacer(minLength: 8)
      if !vm.incoming.isEmpty {
        Button { tab = 2 } label: {
          Text("%@ нових".localized(with: "\(vm.incoming.count)")).font(.caption.bold()).foregroundColor(.black)
            .padding(.horizontal, 12).frame(height: 32).background(limeAccent).clipShape(Capsule())
        }
        .accessibilityLabel("%@ нових запитів".localized(with: "\(vm.incoming.count)"))
      }
      Button { filters = true } label: {
        Image(systemName: "slider.horizontal.3")
          .font(.system(size: 15, weight: .bold))
          .foregroundColor(JourneyVisual.primaryText)
          .frame(width: 42, height: 42)
          .background(Theme.Colors.card)
          .clipShape(Circle())
          .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
      }
      .accessibilityLabel("Фільтри знайомств".localized)
      .accessibilityIdentifier("friends.people.filters")
    }
    .padding(.horizontal, 18)
    .padding(.top, 6)
    .padding(.bottom, 10)
  }
  private var isUITestPreview: Bool {
    #if DEBUG
      ProcessInfo.processInfo.arguments.contains("--preview-friends-people")
        || (ProcessInfo.processInfo.environment["UITESTS"] == "1"
        && (ProcessInfo.processInfo.arguments.contains("--ui-test-friends")
          || ProcessInfo.processInfo.arguments.contains("--ui-test-friends-profile"))
        )
    #else
      false
    #endif
  }
  private var isPeopleCatalogPreview: Bool {
    #if DEBUG
      ProcessInfo.processInfo.arguments.contains("--preview-friends-people")
        || (ProcessInfo.processInfo.environment["UITESTS"] == "1"
        && ProcessInfo.processInfo.arguments.contains("--ui-test-friends"))
    #else
      false
    #endif
  }
  private func loadPeopleCatalogPreview() {
    #if DEBUG
      vm.applyDemoProfiles()
    #endif
  }
  private var isProfileUITestPreview: Bool {
    #if DEBUG
      ProcessInfo.processInfo.environment["UITESTS"] == "1"
        && ProcessInfo.processInfo.arguments.contains("--ui-test-friends-profile")
    #else
      false
    #endif
  }
  private var isEditorUITestPreview: Bool {
    #if DEBUG
      ProcessInfo.processInfo.environment["UITESTS"] == "1"
        && ProcessInfo.processInfo.arguments.contains("--ui-test-friends-editor")
    #else
      false
    #endif
  }
  private var tabs: some View {
    JourneyWorkspaceSwitcher(
      items: [0, 1, 2, 3],
      selection: $tab,
      title: { ["Люди".localized, "Події".localized, "Друзі".localized, "Я".localized][$0] },
      icon: { ["sparkles", "calendar", "person.2.fill", "person.crop.circle"][$0] }
    )
    .padding(.horizontal, 18)
    .padding(.bottom, 4)
  }
  private var peopleMetrics: some View {
    HStack(spacing: 10) {
      peopleMetric(
        icon: "mappin.and.ellipse",
        text: "%@ збігів поруч".localized(with: "\(max(vm.swipeProfiles.count, vm.profiles.count))"))
        .accessibilityIdentifier("friends.people.nearbyCount")
      Rectangle().fill(JourneyVisual.softBorder).frame(width: 1, height: 24)
      peopleMetric(icon: "sparkles", text: peopleLikesText)
    }
    .padding(.horizontal, 18)
    .padding(.top, 18)
  }
  private func peopleMetric(icon: String, text: String) -> some View {
    HStack(spacing: 8) {
      Image(systemName: icon).foregroundColor(JourneyVisual.accentStrong)
      Text(text).lineLimit(1).minimumScaleFactor(0.72)
    }
    .font(.caption.weight(.semibold))
    .foregroundColor(JourneyVisual.primaryText.opacity(0.82))
    .padding(.horizontal, 12)
    .frame(maxWidth: .infinity, minHeight: 42)
    .background(JourneyVisual.elevatedSurface)
    .clipShape(Capsule())
  }
  private var likesBadgeText: String {
    if vm.swipeDeckMeta?.isPremium == true { return "Plus" }
    return vm.swipeDeckMeta?.likesRemaining.map { "\($0)" } ?? "Like"
  }
  private var peopleLikesText: String {
    if vm.swipeDeckMeta?.isPremium == true { return "Like без ліміту".localized }
    if let remaining = vm.swipeDeckMeta?.likesRemaining { return "%@ Like доступно".localized(with: "\(remaining)") }
    return "Приватні Like".localized
  }
  private var showsCatalog: Bool { !FriendNetworkViewModel.swipeCardsEnabled || showPeopleCatalog }
  private var demoBadge: some View {
    Text("DEMO")
      .font(.system(size: 10, weight: .heavy)).tracking(0.8)
      .foregroundColor(JourneyVisual.secondaryText)
      .padding(.horizontal, 8).frame(height: 24)
      .overlay(Capsule().stroke(JourneyVisual.softBorder))
  }
  private func discover(screenHeight: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      if FriendNetworkViewModel.swipeCardsEnabled {
        discoverModePicker
      } else if vm.isShowingDemoProfiles {
        // Without the mode picker the DEMO badge would vanish, and sample profiles would pass for real people.
        HStack(spacing: 8) {
          demoBadge
          Text("Демо-каталог · тестові профілі".localized)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(JourneyVisual.secondaryText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("friends.demo.notice")
      }
      if !showsCatalog {
      if vm.loading && vm.swipeProfiles.isEmpty {
        SkeletonList(rows: 2).padding(.vertical, 12)
      } else if let own = vm.myProfile, own.moderationStatus != "approved", !vm.isShowingDemoProfiles {
        swipeProfileGate(
          title: "Профіль на перевірці".localized,
          text: "Після схвалення social passport тут з’являться персональні знайомства.".localized,
          icon: "checkmark.shield")
      } else if vm.myProfile == nil && !vm.isShowingDemoProfiles {
        swipeProfileGate(
          title: "Створи social passport".localized,
          text: "Інтереси, мови й кантон потрібні, щоб Sweezy знайшов сильні збіги.".localized,
          icon: "person.crop.circle.badge.plus")
      } else if vm.swipeProfiles.isEmpty {
        empty("Нові профілі скоро".localized, "Ти переглянув доступні збіги. Зміни фільтри або повернися завтра.".localized, story: "find-people")
      } else {
        FriendSwipeDeck(
          profiles: vm.swipeProfiles,
          // Header, switcher, toolbar, buttons and the floating tab bar take ~290pt;
          // the card gets the rest so the like/pass buttons never hide under the tab bar.
          cardHeight: min(540, max(320, screenHeight - (showsDismissButton ? 220 : 300))),
          busy: vm.swipeBusy,
          canUndo: vm.lastPassedProfile != nil,
          onDecision: handleSwipe,
          onUndo: { Task { await vm.undoLastPass() } },
          onDetails: openProfile)
      }
      }
      if showsCatalog {
        search
        if vm.loading && vm.profiles.isEmpty {
          SkeletonList(rows: 4)
            .padding(.top, 6)
            .accessibilityIdentifier("friends.search.loading")
        } else if vm.profiles.isEmpty && vm.loadErrors[0] == nil {
          MascotEmptyState(
            title: "Поки нікого не знайшли".localized,
            subtitle: "Спробуй змінити місто або інтереси".localized,
            actionTitle: "Змінити фільтри".localized,
            actionIdentifier: "friends.search.changeFilters",
            spot: .noResults
          ) {
            filters = true
          }
          .padding(.vertical, 12)
        } else {
        title("Усі профілі".localized, sub: "Пошук за ім’ям, містом та інтересом".localized, count: vm.profiles.count)
        LazyVStack(spacing: 13) {
          ForEach(vm.profiles) { profile in
            Button { openProfile(profile) } label: {
              FriendCard(profile: profile, accent: limeAccent)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("friends.profile.\(profile.id)")
          }
        }
      }
      }
    }.padding(.horizontal, 18)
  }
  /// Cards for one-by-one introductions, search for browsing everyone at once.
  private var discoverModePicker: some View {
    HStack(spacing: 8) {
      HStack(spacing: 2) {
        discoverModeButton(
          title: "friends.mode.cards".localized, icon: "rectangle.stack.fill",
          selected: !showPeopleCatalog, identifier: "friends.mode.cards"
        ) { showPeopleCatalog = false }
        discoverModeButton(
          title: "friends.mode.search".localized, icon: "magnifyingglass",
          selected: showPeopleCatalog, identifier: "friends.catalog.toggle"
        ) { showPeopleCatalog = true }
      }
      .padding(3)
      .background(JourneyVisual.softSurface, in: Capsule())
      .fixedSize()
      Spacer(minLength: 4)
      if vm.isShowingDemoProfiles {
        demoBadge
          .accessibilityLabel("Демо-каталог · тестові профілі".localized)
          .accessibilityIdentifier("friends.demo.notice")
      }
      HStack(spacing: 5) {
        Image(systemName: vm.swipeDeckMeta?.isPremium == true ? "infinity" : "heart.fill")
          .font(.system(size: 10, weight: .bold))
          .foregroundColor(JourneyVisual.accentStrong)
        Text(likesBadgeText)
          .font(.system(size: 13, weight: .bold))
          .foregroundColor(JourneyVisual.primaryText)
      }
      .padding(.horizontal, 10).frame(height: 28)
      .background(Theme.Colors.card, in: Capsule())
      .overlay(Capsule().stroke(JourneyVisual.softBorder))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(peopleLikesText)
    }
  }
  private func discoverModeButton(
    title: String, icon: String, selected: Bool, identifier: String,
    action: @escaping () -> Void
  ) -> some View {
    Button {
      withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84)) { action() }
    } label: {
      HStack(spacing: 6) {
        Image(systemName: icon).font(.system(size: 11, weight: .bold))
        Text(title).font(.system(size: 13, weight: .bold))
      }
      .foregroundColor(selected ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
      .padding(.horizontal, 13)
      .frame(height: 32)
      .background {
        if selected {
          Capsule().fill(Theme.Colors.card)
            .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
        }
      }
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier(identifier)
  }
  private var swipeHeader: some View {
    HStack(alignment: .top, spacing: 14) {
      VStack(alignment: .leading, spacing: 5) {
        Text("ТВОЇ ЗБІГИ".localized).font(.caption2.bold()).tracking(1.9).foregroundColor(JourneyVisual.accentText)
        Text("Люди, з якими є спільне".localized).font(.title2.bold()).foregroundColor(JourneyVisual.primaryText)
        Text("Like приватний. Чат відкриється тільки після взаємного вибору.".localized)
          .font(.caption).foregroundColor(JourneyVisual.secondaryText)
      }
      Spacer(minLength: 6)
      Button { filters = true } label: {
        Image(systemName: "slider.horizontal.3")
          .font(.headline).foregroundColor(JourneyVisual.accentStrong)
          .frame(width: 48, height: 48).background(Theme.Colors.card).clipShape(Circle())
          .overlay(Circle().stroke(JourneyVisual.softBorder))
      }
      .accessibilityLabel("Фільтри знайомств".localized)
    }
  }
  private var swipeGuidance: some View {
    HStack(spacing: 10) {
      Image(systemName: vm.swipeDeckMeta?.isPremium == true ? "infinity" : "bolt.heart.fill")
        .foregroundColor(JourneyVisual.accentStrong)
      Text(swipeAllowanceText).font(.caption.bold()).foregroundColor(JourneyVisual.secondaryText)
      Spacer()
      Text("← PASS   LIKE →").font(.caption2.bold()).tracking(0.8).foregroundColor(JourneyVisual.secondaryText)
    }
  }
  private var swipeAllowanceText: String {
    if vm.swipeDeckMeta?.isPremium == true { return "Plus · безлімітні Like".localized }
    if let remaining = vm.swipeDeckMeta?.likesRemaining { return "Ще %@ Like цього тижня".localized(with: "\(remaining)") }
    return "Взаємні знайомства без відкритих контактів".localized
  }
  private func swipeProfileGate(title: String, text: String, icon: String) -> some View {
    MascotEmptyState(
      title: title,
      subtitle: text,
      pose: icon == "checkmark.shield" ? .documents : .welcome,
      actionTitle: vm.myProfile == nil ? "Створити профіль".localized : "Переглянути профіль".localized
    ) {
      editor = true
    }
  }
  private func openProfile(_ profile: SocialProfile) {
    if !profile.id.hasPrefix("preview-") {
      Task { try? await FriendsAPI.recordVisit(profile.id, invisible: subscription.isPremium && invisibleBrowsing) }
    }
    selected = profile
  }
  private func handleSwipe(_ profile: SocialProfile, _ decision: String) {
    Task {
      let result = await vm.swipe(profile, decision: decision)
      if vm.swipeNeedsPlus { paywall = true; return }
      if result?.isMatch == true {
        activeMatch = SocialMatchPresentation(profile: profile, conversationID: result?.conversationID)
      }
    }
  }
  private var search: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        HStack(spacing: 10) {
          Image(systemName: "magnifyingglass").foregroundColor(JourneyVisual.secondaryText)
          TextField("Ім’я, місто або інтерес".localized, text: $vm.query)
            .foregroundColor(JourneyVisual.primaryText)
            .submitLabel(.search)
            .onSubmit { Task { await vm.reload() } }
            .accessibilityIdentifier("friends.search.query")
          if !vm.query.isEmpty {
            Button {
              vm.query = ""
              Task { await vm.reload() }
            } label: {
              Image(systemName: "xmark.circle.fill").foregroundColor(JourneyVisual.secondaryText)
            }
            .accessibilityLabel("common.clear".localized)
          }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(Theme.Colors.card, in: Capsule())
        .overlay(Capsule().stroke(JourneyVisual.softBorder))
        Button { filters = true } label: {
          Image(systemName: "slider.horizontal.3")
            .font(.headline)
            .foregroundColor(.black)
            .frame(width: 52, height: 52)
            .background(limeAccent, in: Circle())
        }
        .accessibilityLabel("Фільтри".localized)
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack {
          chip("Усі".localized, active: vm.interest == nil) { vm.interest = nil }
          ForEach(SocialInterest.allCases) { i in
            chip(i.title, icon: i.icon, active: vm.interest == i) {
              vm.interest = vm.interest == i ? nil : i
            }
          }
        }
      }
      .scrollClipDisabled()
      .onChange(of: vm.interest) { _, _ in Task { await vm.reload() } }
      HStack(spacing: 10) {
        buddyTile(title: "friends.buddy.travel".localized, subtitle: "friends.buddy.travel.subtitle".localized, icon: "airplane", interest: .travel)
        buddyTile(title: "friends.buddy.activity".localized, subtitle: "friends.buddy.activity.subtitle".localized, icon: "figure.run", interest: .sports)
      }
      if let remaining = vm.searchMeta?.requestsRemaining {
        Label("%@ запитів цього тижня".localized(with: "\(remaining)"), systemImage: "paperplane")
          .font(.caption).foregroundColor(JourneyVisual.secondaryText)
      }
      if vm.searchMeta?.isLimited == true {
        Button {
          paywall = true
        } label: {
          HStack {
            Label("Показати всі збіги".localized, systemImage: "star.fill")
            Spacer()
            Image(systemName: "arrow.right")
          }
          .font(.subheadline.bold()).foregroundColor(.black).padding(.horizontal, 16)
          .frame(height: 48)
          .background(limeAccent).clipShape(Capsule())
        }
      }
    }
  }
  private func buddyTile(title: String, subtitle: String, icon: String, interest: SocialInterest) -> some View {
    Button {
      guard subscription.isPremium else { paywall = true; return }
      vm.interest = interest; vm.nearby = true
      Task { await vm.reload() }
    } label: {
      HStack(spacing: 10) {
        Image(systemName: icon)
          .font(.system(size: 14, weight: .bold))
          .foregroundColor(JourneyVisual.accentStrong)
          .frame(width: 34, height: 34)
          .background(JourneyVisual.softSurface, in: Circle())
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 4) {
            Text(title).font(.system(size: 13, weight: .bold))
            if !subscription.isPremium {
              Image(systemName: "star.fill").font(.system(size: 9)).foregroundColor(JourneyVisual.accentStrong)
            }
          }
          Text(subtitle).font(.system(size: 10, weight: .medium)).foregroundColor(JourneyVisual.secondaryText)
            .lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundColor(JourneyVisual.primaryText)
        Spacer(minLength: 0)
      }
      .padding(10)
      .frame(maxWidth: .infinity)
      .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(JourneyVisual.softBorder))
    }
    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
  }
  private var events: some View {
    VStack(alignment: .leading, spacing: 16) {
      title("Зустрінемось там".localized, sub: "Події, де легко почати розмову".localized, count: vm.events.count)
      if vm.events.isEmpty {
        empty("Подій поки немає".localized, "Спробуй інший кантон або повернися пізніше.".localized, story: "events")
      } else {
        ForEach(vm.events) { e in eventCard(e) }
      }
    }.padding(.horizontal, 18)
  }
  /// Poster-style row: a calendar tile you can scan down the list, then what, where and who.
  private func eventCard(_ e: SocialEvent) -> some View {
    let going = e.myStatus == "going"
    let locale = AppLanguage.current.locale
    return VStack(alignment: .leading, spacing: 14) {
      Button { event = e } label: {
        HStack(alignment: .top, spacing: 14) {
          VStack(spacing: 0) {
            Text(e.startsAt.formatted(.dateTime.month(.abbreviated).locale(locale)).uppercased())
              .font(.system(size: 11, weight: .heavy)).tracking(0.6)
            Text(e.startsAt.formatted(.dateTime.day().locale(locale)))
              .font(.system(size: 26, weight: .heavy))
            Text(e.startsAt.formatted(.dateTime.weekday(.abbreviated).locale(locale)))
              .font(.system(size: 11, weight: .semibold))
              .opacity(0.65)
          }
          .foregroundColor(e.isRecommended ? .black : JourneyVisual.primaryText)
          .frame(width: 62, height: 76)
          .background(
            e.isRecommended ? JourneyVisual.lime : JourneyVisual.softSurface,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous))

          VStack(alignment: .leading, spacing: 6) {
            Text(e.title)
              .font(.system(size: 17, weight: .bold))
              .foregroundColor(JourneyVisual.primaryText)
              .lineLimit(2)
              .multilineTextAlignment(.leading)
              .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 5) {
              Image(systemName: "clock")
              Text(e.startsAt.formatted(.dateTime.hour().minute().locale(locale)))
              Text("·")
              Image(systemName: "mappin")
              Text(e.city).lineLimit(1)
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(JourneyVisual.secondaryText)
            if let reason = e.recommendationReason, !reason.isEmpty {
              Label(reason, systemImage: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(JourneyVisual.accentText)
                .lineLimit(2)
            }
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .combine)

      HStack(spacing: 10) {
        Button {
          Task { await vm.attend(e) }
        } label: {
          Label(going ? "Я йду".localized : "Піти".localized, systemImage: going ? "checkmark" : "plus")
            .font(.system(size: 14, weight: .bold))
            .foregroundColor(going ? JourneyVisual.primaryText : .black)
            .padding(.horizontal, 16).frame(height: 38)
            .background(going ? JourneyVisual.lime.opacity(0.22) : JourneyVisual.lime, in: Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        if going {
          Button {
            Task {
              do {
                vm.profiles = try await FriendsAPI.profiles(eventID: e.id).items
                tab = 0
              } catch { vm.error = error.localizedDescription }
            }
          } label: {
            Text("Хто буде".localized)
              .font(.system(size: 14, weight: .bold))
              .foregroundColor(JourneyVisual.primaryText)
              .padding(.horizontal, 14).frame(height: 38)
              .background(JourneyVisual.softSurface, in: Capsule())
          }
          .buttonStyle(.plain)
          if e.groupChatAvailable {
            Button { eventChat = e } label: {
              Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .frame(width: 38, height: 38)
                .background(JourneyVisual.softSurface, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Чат події".localized)
          }
        }
        Spacer(minLength: 0)
        Label("\(e.attendeeCount)", systemImage: "person.2.fill")
          .font(.system(size: 13, weight: .bold))
          .foregroundColor(JourneyVisual.secondaryText)
          .accessibilityLabel("%@ учасників".localized(with: "\(e.attendeeCount)"))
      }
    }
    .padding(14)
    .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(JourneyVisual.softBorder))
    .shadow(color: .black.opacity(0.04), radius: 10, y: 4)
  }
  private var connections: some View {
    VStack(alignment: .leading, spacing: 18) {
      title("Твоє коло".localized, sub: "Заявки та активні друзі".localized, count: vm.friends.count)
      if !vm.incoming.isEmpty {
        Text("НОВІ ЗАПИТИ".localized).font(.caption.bold()).tracking(1.5).foregroundColor(JourneyVisual.accentText)
        ForEach(vm.incoming) { c in connectionRow(c, incoming: true) }
      }
      if !vm.friends.isEmpty {
        Text("ДРУЗІ".localized).font(.caption.bold()).tracking(1.5).foregroundColor(JourneyVisual.secondaryText)
        ForEach(vm.friends) { c in connectionRow(c, incoming: false) }
      }
      if vm.incoming.isEmpty && vm.friends.isEmpty {
        empty(
          "Коло ще формується".localized,
          "Знайди людину зі спільними інтересами та надішли коротке привітання.".localized)
      }
    }.padding(.horizontal, 18)
  }
  private func connectionRow(_ c: FriendConnection, incoming: Bool) -> some View {
    HStack(spacing: 12) {
      avatar(c.otherProfile)
      VStack(alignment: .leading) {
        Text(c.otherProfile.displayName).font(.headline).foregroundColor(JourneyVisual.primaryText)
        Text(c.sharedInterests.map { $0.title }.joined(separator: " · ")).font(.caption)
          .foregroundColor(JourneyVisual.secondaryText).lineLimit(1)
      }
      Spacer()
      if incoming {
        Button {
          Task { _ = await vm.decide(c, accept: true) }
        } label: {
          Image(systemName: "checkmark").foregroundColor(.black).frame(width: 40, height: 40)
            .background(limeAccent).clipShape(Circle())
        }
        HStack(spacing: 10) {
          Button {
            guard subscription.isPremium else { paywall = true; return }
            Task { await vm.loadVisitors(); showVisitors = true }
          } label: {
            Label("Гості профілю".localized, systemImage: "eye.fill").frame(maxWidth: .infinity, minHeight: 50)
          }
          Toggle(isOn: Binding(get: { invisibleBrowsing }, set: { value in
            if subscription.isPremium { invisibleBrowsing = value } else { paywall = true }
          })) { Label("Невидимий".localized, systemImage: "eye.slash.fill") }
          .toggleStyle(.button).frame(maxWidth: .infinity, minHeight: 50)
        }.font(.caption.bold()).foregroundColor(JourneyVisual.accentText)
      } else if let id = c.conversationID {
        Button {
          Task {
            do { conversation = try await ChatAPI.conversation(id: id) } catch {
              vm.error = error.localizedDescription
            }
          }
        } label: {
          Image(systemName: "message.fill").foregroundColor(JourneyVisual.accentStrong)
        }
      }
    }.padding(14).background(JourneyVisual.elevatedSurface).clipShape(RoundedRectangle(cornerRadius: 20))
  }
  private var profile: some View {
    VStack(alignment: .leading, spacing: 18) {
      if let p = vm.myProfile {
        VStack(alignment: .leading, spacing: 18) {
          moderationBanner(status: p.moderationStatus, reason: p.moderationReason)
          HStack(spacing: 15) {
            avatar(p).scaleEffect(1.2)
            VStack(alignment: .leading, spacing: 4) {
              Text("friends.passport.badge".localized).font(.caption2.bold()).tracking(1.8).foregroundColor(
                JourneyVisual.accentText)
              Text(p.displayName).font(.title2.bold()).foregroundColor(JourneyVisual.primaryText)
              Text("\(p.city) · \(p.canton)").font(.subheadline).foregroundColor(JourneyVisual.primaryText)
            }
            Spacer()
            Image(systemName: "checkmark.shield.fill").font(.title2).foregroundColor(JourneyVisual.accentStrong)
          }
          Text(p.bio).foregroundColor(JourneyVisual.secondaryText)
          FlowLayout(spacing: 8) {
            ForEach(p.interests) { i in
              Label(i.title, systemImage: i.icon).font(.caption.bold()).foregroundColor(JourneyVisual.primaryText)
                .padding(.horizontal, 11).padding(.vertical, 8).background(
                  limeAccent.opacity(0.12)
                ).clipShape(Capsule()).overlay(Capsule().stroke(limeAccent.opacity(0.2)))
            }
          }
        }.padding(20).background(
          LinearGradient(
            colors: [forest, .white.opacity(0.035)], startPoint: .topLeading,
            endPoint: .bottomTrailing)
        ).clipShape(RoundedRectangle(cornerRadius: 28)).overlay(
          RoundedRectangle(cornerRadius: 28).stroke(limeAccent.opacity(0.25)))
        Button {
          editor = true
        } label: {
          HStack {
            Text("Редагувати social passport".localized).font(.headline)
            Spacer()
            Image(systemName: "arrow.up.right")
          }.foregroundColor(.black).padding(.horizontal, 20).frame(
            maxWidth: .infinity, minHeight: 58
          )
          .background(limeAccent).clipShape(RoundedRectangle(cornerRadius: 19))
        }
        Text("Твої контакти не публікуються. Видимість участі у подіях контролюється окремо.".localized).font(
          .caption
        ).foregroundColor(JourneyVisual.secondaryText)
        Button {
          if subscription.isPremium {
            Task { if await vm.boost() {} }
          } else {
            paywall = true
          }
        } label: {
          HStack {
            Label("Підняти профіль на 7 днів".localized, systemImage: "bolt.fill")
            Spacer()
            Text("PLUS").font(.caption.bold())
          }
          .foregroundColor(JourneyVisual.accentText).padding(16).background(limeAccent.opacity(0.08)).clipShape(
            RoundedRectangle(cornerRadius: 18)
          ).overlay(RoundedRectangle(cornerRadius: 18).stroke(limeAccent.opacity(0.2)))
        }
      } else {
        profileLaunchCard
      }
    }.padding(.horizontal, 18)
  }
  private func moderationBanner(status: String, reason: String?) -> some View {
    let pending = status == "pending"
    let rejected = status == "rejected"
    return HStack(alignment: .top, spacing: 11) {
      Image(systemName: pending ? "clock.badge.checkmark" : rejected ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
      VStack(alignment: .leading, spacing: 3) {
        Text(pending ? "Профіль на перевірці".localized : rejected ? "Профіль потребує змін".localized : "Профіль схвалено".localized).font(.subheadline.bold())
        Text(rejected ? (reason ?? "Відредагуй дані та надішли профіль повторно.".localized) : pending ? "Після схвалення профіль з’явиться у пошуку людей.".localized : "Профіль видимий у каталозі.".localized).font(.caption)
      }
      Spacer()
    }
    .foregroundColor(rejected ? .orange : limeAccent)
    .padding(14).background((rejected ? Color.orange : limeAccent).opacity(0.09))
    .clipShape(RoundedRectangle(cornerRadius: 16))
  }
  /// First visit to the "Я" tab: the people scene, what the passport is in three steps, one button.
  private var profileLaunchCard: some View {
    VStack(alignment: .leading, spacing: 0) {
      StoryScene(name: "find-people", height: 190, cornerRadius: 0)
        .overlay(alignment: .topLeading) {
          HStack(spacing: 6) {
            Circle().fill(limeAccent).frame(width: 7, height: 7)
            Text("friends.launch.eyebrow".localized)
              .font(.system(size: 11, weight: .heavy)).tracking(1)
              .foregroundColor(JourneyVisual.primaryText)
          }
          .padding(.horizontal, 10).frame(height: 28)
          .background(Theme.Colors.card.opacity(0.94), in: Capsule())
          .padding(14)
        }
      VStack(alignment: .leading, spacing: 18) {
        VStack(alignment: .leading, spacing: 8) {
          SceneTitleText(text: "Створи свій\nsocial passport".localized, size: 30)
          Text("Знайомства за інтересами, подіями та кантоном.".localized)
            .font(.system(size: 15, weight: .medium))
            .foregroundColor(JourneyVisual.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 12) {
          launchStep(1, "Інтереси".localized, "Обери теми, які тебе захоплюють".localized)
          launchStep(2, "Формат зустрічей".localized, "Прогулянки, спорт, кава або події".localized)
          launchStep(3, "Приватність".localized, "Контакти приховані, контроль завжди твій".localized)
        }
        AuthPrimaryButton(title: "Створити social passport".localized, identifier: "friends.passport.create") {
          editor = true
        }
        Label("Професійний профіль залишається окремим".localized, systemImage: "checkmark.shield.fill")
          .font(.system(size: 12, weight: .medium))
          .foregroundColor(JourneyVisual.secondaryText)
          .frame(maxWidth: .infinity)
      }
      .padding(20)
    }
    .background(Theme.Colors.card)
    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(JourneyVisual.softBorder))
    .stillShadow(RoundedRectangle(cornerRadius: 28, style: .continuous), color: .black.opacity(0.06), radius: 18, y: 8)
  }
  private func launchStep(_ number: Int, _ title: String, _ subtitle: String) -> some View {
    HStack(spacing: 12) {
      Text("\(number)")
        .font(.system(size: 15, weight: .heavy, design: .rounded))
        .foregroundColor(.black)
        .frame(width: 34, height: 34)
        .background(limeAccent, in: Circle())
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 15, weight: .bold)).foregroundColor(JourneyVisual.primaryText)
        Text(subtitle).font(.system(size: 13)).foregroundColor(JourneyVisual.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
  }
  private func title(_ text: String, sub: String, count: Int) -> some View {
    HStack {
      VStack(alignment: .leading) {
        Text(text).font(.title2.bold()).foregroundColor(JourneyVisual.primaryText)
        Text(sub).font(.caption).foregroundColor(JourneyVisual.secondaryText)
      }
      Spacer()
      Text("\(count)").font(.headline.bold()).foregroundColor(.black).frame(width: 38, height: 38)
        .background(limeAccent).clipShape(Circle())
    }
  }
  private func empty(_ t: String, _ s: String, story: String? = nil) -> some View {
    MascotEmptyState(title: t, subtitle: s, story: story)
  }
  private func chip(_ text: String, icon: String? = nil, active: Bool, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      HStack {
        if let icon { Image(systemName: icon) }
        Text(text)
      }.font(.caption.bold()).foregroundColor(active ? .black : JourneyVisual.secondaryText).padding(
        .horizontal, 14
      ).frame(minHeight: Theme.Layout.minimumTouchTarget).background(active ? limeAccent : JourneyVisual.softSurface).clipShape(
        Capsule()
      )
      .overlay(Capsule().stroke(JourneyVisual.softBorder))
    }
  }
  private func avatar(_ p: SocialProfile) -> some View {
    Text(p.initials).font(.headline.bold()).foregroundColor(.black).frame(width: 48, height: 48)
      .background(
        LinearGradient(
          colors: [limeAccent, mintGlow], startPoint: .topLeading, endPoint: .bottomTrailing)
      ).clipShape(Circle())
  }
}

private struct FriendVisitorsView: View {
  @Environment(\.dismiss) private var dismiss
  let visitors: [SocialProfileVisitor]
  var body: some View {
    NavigationStack {
      ZStack {
        JourneyAmbientBackground()
        ScrollView {
          LazyVStack(spacing: 12) {
            if visitors.isEmpty {
              ContentUnavailableView("Гостей ще немає".localized, systemImage: "eye", description: Text("Тут з’являться люди, які відкривали твій social passport.".localized))
            } else {
              ForEach(visitors) { item in
                HStack(spacing: 13) {
                  Text(item.profile.initials).font(.headline.bold()).foregroundStyle(.black).frame(width: 48, height: 48).background(JourneyVisual.lime).clipShape(Circle())
                  VStack(alignment: .leading, spacing: 3) { Text(item.profile.displayName).font(.headline).foregroundStyle(JourneyVisual.primaryText); Text("%@ · %@ переглядів".localized(with: "\(item.profile.city)", "\(item.visitCount)")).font(.caption).foregroundStyle(JourneyVisual.secondaryText) }
                  Spacer(); Text(item.lastVisitedAt, style: .relative).font(.caption2).foregroundStyle(JourneyVisual.secondaryText)
                }.padding(14).background(JourneyVisual.elevatedSurface).clipShape(RoundedRectangle(cornerRadius: 18))
              }
            }
          }.padding(18)
        }
      }.navigationTitle("Гості профілю".localized).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрити".localized) { dismiss() } } }
    }
  }
}

private struct FriendCard: View {
  let profile: SocialProfile
  let accent: Color

  private var previewImageName: String? {
    guard profile.id.hasPrefix("preview-") else { return nil }
    let name = profile.id.replacingOccurrences(of: "preview-", with: "friend-preview-")
    return UIImage(named: name) == nil ? nil : name
  }

  var body: some View {
    HStack(spacing: 14) {
      avatar
        .frame(width: 62, height: 62)
        .clipShape(Circle())
        .overlay(Circle().stroke(JourneyVisual.lime.opacity(0.55), lineWidth: 2))

      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          Text(profile.displayName)
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(JourneyVisual.primaryText)
            .lineLimit(1)
          if profile.isVerified {
            Image(systemName: "checkmark.seal.fill")
              .font(.system(size: 13))
              .foregroundColor(JourneyVisual.accentStrong)
          }
        }

        HStack(spacing: 5) {
          Image(systemName: "mappin")
            .font(.system(size: 10, weight: .bold))
          Text("\(profile.city) · \(profile.canton)")
          if let distance = profile.distanceKM {
            Text("· %@ км".localized(with: "\(distance)"))
          }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(JourneyVisual.secondaryText)
        .lineLimit(1)

        HStack(spacing: 6) {
          ForEach(Array(profile.sharedInterests.prefix(2))) { interest in
            Label(interest.title, systemImage: interest.icon)
              .font(.system(size: 10, weight: .bold))
              .foregroundColor(JourneyVisual.primaryText)
              .lineLimit(1)
              .fixedSize()
              .padding(.horizontal, 8)
              .frame(height: 24)
              .background(JourneyVisual.softSurface)
              .clipShape(Capsule())
              .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
          }
        }
      }

      Spacer(minLength: 6)

      VStack(spacing: 2) {
        Text("\(profile.matchScore)%")
          .font(.system(size: 15, weight: .black))
          .foregroundColor(JourneyVisual.accentStrong)
        Text("збіг".localized)
          .font(.system(size: 10, weight: .semibold))
          .foregroundColor(JourneyVisual.secondaryText)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(JourneyVisual.lime.opacity(0.16))
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    .padding(14)
    .background(Theme.Colors.card)
    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
  }

  @ViewBuilder private var avatar: some View {
    if let previewImageName {
      Image(previewImageName).resizable().scaledToFill()
    } else if let raw = profile.avatarURL, let url = APIClient.resolveMediaURL(raw) {
      CachedAsyncImage(url: url, size: .thumbnail) { initialsAvatar }
    } else {
      initialsAvatar
    }
  }

  private var initialsAvatar: some View {
    Text(profile.initials)
      .font(.system(size: 20, weight: .black))
      .foregroundColor(.black)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(
        LinearGradient(
          colors: [accent, Color(red: 0.63, green: 0.93, blue: 0.62)],
          startPoint: .topLeading, endPoint: .bottomTrailing)
      )
  }
}

/// Full profile: portrait on top, a paper sheet with who they are and what you share,
/// and the one action that matters pinned to the bottom.
private struct FriendProfileDetail: View {
  @Environment(\.dismiss) var dismiss
  let profile: SocialProfile
  @ObservedObject var vm: FriendNetworkViewModel
  @Binding var conversation: ChatConversation?
  @State var message = ""
  /// The photo has scrolled away. A flag, not the offset: the offset would redraw the page on every frame.
  @State private var isCollapsed = false
  @State private var showPlusPaywall = false
  private var isDemo: Bool { profile.id.hasPrefix("preview-") }
  private var sharedSet: Set<SocialInterest> { Set(profile.sharedInterests) }
  private var orderedInterests: [SocialInterest] {
    profile.interests.sorted { sharedSet.contains($0) && !sharedSet.contains($1) }
  }

  var body: some View {
    ZStack(alignment: .top) {
      JourneyPageBackground()
      ScrollView(showsIndicators: false) {
        VStack(spacing: 0) {
          hero
          sheet.padding(.top, -28)
        }
        .padding(.bottom, 20)
      }
      .ignoresSafeArea(edges: .top)
      .scrollDismissesKeyboard(.interactively)
      .onScrollGeometryChange(for: Bool.self) { geometry in
        geometry.contentOffset.y + geometry.contentInsets.top > 330
      } action: { _, collapsed in
        isCollapsed = collapsed
      }
      topBar
    }
    .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
    .fullScreenCover(isPresented: $showPlusPaywall) { SubscriptionView(source: .people) }
  }

  private var hero: some View {
    Color.clear
      .frame(height: 460)
      .overlay { portrait }
      .clipped()
      .overlay(alignment: .top) {
        LinearGradient(colors: [.black.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom)
          .frame(height: 120)
      }
      .accessibilityHidden(true)
  }

  @ViewBuilder private var portrait: some View {
    if isDemo {
      Image(profile.id.replacingOccurrences(of: "preview-", with: "friend-preview-"))
        .resizable().scaledToFill()
    } else if let raw = profile.avatarURL, let url = APIClient.resolveMediaURL(raw) {
      CachedAsyncImage(url: url, size: .cover) { initialsArt }
    } else {
      initialsArt
    }
  }

  private var initialsArt: some View {
    ZStack {
      LinearGradient(
        colors: [JourneyVisual.lime.opacity(0.55), JourneyVisual.softSurface],
        startPoint: .topLeading, endPoint: .bottomTrailing)
      Text(profile.initials)
        .font(.system(size: 96, weight: .black))
        .foregroundColor(JourneyVisual.primaryText.opacity(0.8))
    }
  }

  private var sheet: some View {
    VStack(alignment: .leading, spacing: 22) {
      identity
      matchCard
      if !profile.bio.isEmpty {
        section("Про мене".localized) {
          Text(profile.bio)
            .font(.system(size: 16))
            .foregroundColor(JourneyVisual.primaryText.opacity(0.86))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      if !orderedInterests.isEmpty {
        section("Інтереси".localized) {
          FlowLayout(spacing: 8) {
            ForEach(orderedInterests) { interest in
              chip(interest.title, icon: interest.icon, highlighted: sharedSet.contains(interest))
            }
          }
        }
      }
      if !profile.meetupFormats.isEmpty || !profile.availability.isEmpty {
        section("Як зустрітися".localized) {
          FlowLayout(spacing: 8) {
            ForEach(profile.meetupFormats) { format in
              chip(format.title, icon: format.symbol, highlighted: false)
            }
            ForEach(profile.availability) { slot in
              chip(slot.title, icon: slot.icon, highlighted: false)
            }
          }
        }
      }
      if !profile.languages.isEmpty {
        section("Мови".localized) {
          FlowLayout(spacing: 8) {
            ForEach(profile.languages, id: \.self) { code in
              chip(languageName(code), icon: "globe", highlighted: false)
            }
          }
        }
      }
      Label("Зустрічайся у публічному місці. Не надсилай гроші або документи незнайомим людям.".localized, systemImage: "checkmark.shield.fill")
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(JourneyVisual.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 20)
    .padding(.top, 24)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
        .fill(JourneyVisual.pageBackground)
        .shadow(color: .black.opacity(0.12), radius: 16, y: -6)
    )
  }

  private var identity: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(profile.displayName)
          .font(.system(size: 30, weight: .bold))
          .tracking(-0.4)
          .foregroundColor(JourneyVisual.primaryText)
          .lineLimit(1).minimumScaleFactor(0.7)
        if let age = profile.ageBand, !age.isEmpty {
          Text(age.replacingOccurrences(of: "-", with: "–"))
            .font(.system(size: 20, weight: .medium))
            .foregroundColor(JourneyVisual.secondaryText)
        }
        if profile.isVerified {
          Image(systemName: "checkmark.seal.fill")
            .font(.system(size: 18))
            .foregroundColor(JourneyVisual.accentStrong)
        }
      }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      HStack(spacing: 6) {
        Image(systemName: "mappin")
        Text("\(profile.city) · \(profile.canton)")
        if let distance = profile.distanceKM {
          Text("·")
          Text("%@ км".localized(with: "\(distance)"))
        }
        if profile.residencyStage == "newcomer" {
          Text("НОВИЙ У ШВЕЙЦАРІЇ".localized)
            .font(.system(size: 10, weight: .heavy)).tracking(0.6)
            .foregroundColor(.black)
            .padding(.horizontal, 8).frame(height: 22)
            .background(JourneyVisual.lime, in: Capsule())
            .padding(.leading, 4)
        }
      }
      .font(.system(size: 14, weight: .medium))
      .foregroundColor(JourneyVisual.secondaryText)
    }
  }

  private var matchCard: some View {
    HStack(alignment: .center, spacing: 14) {
      ZStack {
        Circle().stroke(JourneyVisual.lime.opacity(0.3), lineWidth: 6)
        Circle()
          .trim(from: 0, to: CGFloat(min(100, max(0, profile.matchScore))) / 100)
          .stroke(JourneyVisual.accentStrong, style: StrokeStyle(lineWidth: 6, lineCap: .round))
          .rotationEffect(.degrees(-90))
        Text("\(profile.matchScore)%")
          .font(.system(size: 15, weight: .heavy))
          .foregroundColor(JourneyVisual.primaryText)
      }
      .frame(width: 58, height: 58)
      VStack(alignment: .leading, spacing: 4) {
        Text("%@%% збіг".localized(with: "\(profile.matchScore)"))
          .font(.system(size: 16, weight: .bold))
          .foregroundColor(JourneyVisual.primaryText)
        Text(matchSummary)
          .font(.system(size: 13, weight: .medium))
          .foregroundColor(JourneyVisual.secondaryText)
          .lineLimit(3)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
    .padding(14)
    .background(JourneyVisual.lime.opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .accessibilityElement(children: .combine)
  }

  private var matchSummary: String {
    if !profile.matchReasons.isEmpty { return profile.matchReasons.prefix(2).joined(separator: " · ") }
    let shared = profile.sharedInterests.prefix(3).map(\.title)
    return shared.isEmpty ? profile.city : shared.joined(separator: " · ")
  }

  private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title.uppercased())
        .font(.system(size: 11, weight: .heavy)).tracking(1)
        .foregroundColor(JourneyVisual.secondaryText)
      content()
    }
  }

  private func chip(_ title: String, icon: String, highlighted: Bool) -> some View {
    Label(title, systemImage: icon)
      .font(.system(size: 13, weight: .semibold))
      .foregroundColor(highlighted ? .black : JourneyVisual.primaryText)
      .padding(.horizontal, 12).frame(height: 34)
      .background(highlighted ? JourneyVisual.lime : Theme.Colors.card, in: Capsule())
      .overlay(Capsule().stroke(highlighted ? Color.clear : JourneyVisual.softBorder))
  }

  private func languageName(_ code: String) -> String {
    AppLanguage.current.locale.localizedString(forLanguageCode: code)?.capitalized(with: AppLanguage.current.locale) ?? code.uppercased()
  }

  private var topBar: some View {
    let collapsed = isCollapsed
    return HStack(spacing: 10) {
      Button { dismiss() } label: { glassIcon("xmark") }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        .accessibilityLabel("Закрити".localized)
      Text(profile.displayName)
        .font(.system(size: 16, weight: .bold))
        .foregroundColor(JourneyVisual.primaryText)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(collapsed ? 1 : 0)
        .accessibilityHidden(true)
      if !isDemo {
        Menu {
          Button("Поскаржитися".localized, role: .destructive) {
            Task {
              do { try await FriendsAPI.report(profile.id) } catch { vm.error = error.localizedDescription }
            }
          }
          Button("Заблокувати".localized, role: .destructive) {
            Task {
              do {
                try await FriendsAPI.block(profile.id)
                dismiss()
              } catch { vm.error = error.localizedDescription }
            }
          }
        } label: { glassIcon("ellipsis") }
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 6)
    .padding(.bottom, 8)
    .background {
      Rectangle()
        .fill(JourneyVisual.pageBackground)
        .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.softBorder).frame(height: 0.5) }
        .ignoresSafeArea(edges: .top)
        .opacity(collapsed ? 1 : 0)
    }
    .animation(.easeOut(duration: 0.2), value: collapsed)
  }

  private func glassIcon(_ name: String) -> some View {
    Image(systemName: name)
      .font(.system(size: 15, weight: .bold))
      .foregroundColor(JourneyVisual.primaryText)
      .frame(width: 42, height: 42)
      .background(Theme.Colors.card.opacity(0.94), in: Circle())
      .overlay(Circle().stroke(JourneyVisual.softBorder))
      .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
  }

  @ViewBuilder private var actionBar: some View {
    VStack(spacing: 10) {
      if isDemo {
        Label("Демо-профіль · дії вимкнені".localized, systemImage: "sparkles")
          .font(.system(size: 15, weight: .semibold))
          .foregroundColor(JourneyVisual.secondaryText)
          .frame(maxWidth: .infinity).frame(height: 52)
          .background(JourneyVisual.softSurface, in: Capsule())
      } else if profile.connectionState == "accepted", let id = profile.conversationID {
        primaryButton("Відкрити чат".localized, icon: "bubble.left.and.bubble.right.fill") {
          Task { conversation = try? await ChatAPI.conversation(id: id) }
        }
      } else if profile.connectionState == "none" {
        TextField("Коротко привітайся…".localized, text: $message, axis: .vertical)
          .font(.system(size: 15))
          .lineLimit(1...3)
          .foregroundColor(JourneyVisual.primaryText)
          .padding(.horizontal, 16).padding(.vertical, 12)
          .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(JourneyVisual.softBorder))
        primaryButton("Запропонувати дружбу".localized, icon: "hand.wave.fill") {
          Task {
            if await vm.connect(profile, message: message) {
              dismiss()
            } else if vm.requestNeedsPlus {
              showPlusPaywall = true
            }
          }
        }
      } else {
        Label(
          profile.connectionState == "incoming"
            ? "Заявка очікує твоєї відповіді".localized : "Заявку надіслано".localized,
          systemImage: profile.connectionState == "incoming" ? "bell.badge.fill" : "paperplane.fill"
        )
        .font(.system(size: 15, weight: .semibold))
        .foregroundColor(JourneyVisual.secondaryText)
        .frame(maxWidth: .infinity).frame(height: 52)
        .background(JourneyVisual.softSurface, in: Capsule())
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 10)
    .padding(.bottom, 6)
    .background(.ultraThinMaterial)
  }

  private func primaryButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Label(title, systemImage: icon)
        .font(.system(size: 16, weight: .bold))
        .foregroundColor(.black)
        .frame(maxWidth: .infinity).frame(height: 52)
        .background(JourneyVisual.lime, in: Capsule())
        .festiveSnow(cornerRadius: 26)
        .shadow(color: JourneyVisual.lime.opacity(0.4), radius: 14, y: 6)
    }
    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
  }
}

private struct FriendSearchFilters: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var vm: FriendNetworkViewModel
  @Binding var showPaywall: Bool
  @StateObject private var subscription = SubscriptionManager.shared
  private let lime = JourneyVisual.lime
  private let languages = ["UK", "DE", "FR", "IT", "EN", "RU"]
  var body: some View {
    NavigationStack {
      ZStack {
        JourneyAmbientBackground()
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            header("Локація".localized, icon: "mappin.and.ellipse")
            Menu {
              Button("Усі кантони".localized) { vm.canton = nil }
              ForEach(SwissCanton.all, id: \.code) { c in
                Button("\(c.name) · \(c.code)") { vm.canton = c.code }
              }
            } label: {
              filterRow("Кантон".localized, value: vm.canton ?? "Усі".localized)
            }
            plusSection("Радіус".localized, icon: "location.circle.fill") {
              Picker("Радіус".localized, selection: $vm.maxDistanceKM) {
                Text("Будь-який".localized).tag(Int?.none)
                ForEach([10, 25, 50, 100], id: \.self) { Text("до %@ км".localized(with: "\($0)")).tag(Optional($0)) }
              }.pickerStyle(.segmented)
            }
            plusSection("Мова".localized, icon: "character.bubble.fill") {
              chipRow(languages, selected: vm.language) {
                vm.language = vm.language == $0 ? nil : $0
              }
            }
            plusSection("Вік".localized, icon: "person.2.fill") {
              chipRow(SocialAgeBand.allCases.map(\.rawValue), selected: vm.ageBand) {
                vm.ageBand = vm.ageBand == $0 ? nil : $0
              }
            }
            plusSection("Досвід у Швейцарії".localized, icon: "flag.fill") {
              chipRow(
                ["Нові мешканці".localized, "Давно тут".localized],
                selected: vm.residency == "newcomer"
                  ? "Нові мешканці".localized : vm.residency == "established" ? "Давно тут".localized : nil
              ) { vm.residency = $0 == "Нові мешканці".localized ? "newcomer" : "established" }
            }
            plusSection("Нові люди поруч".localized, icon: "dot.radiowaves.left.and.right") {
              Toggle("Показати профілі в радіусі 25 км".localized, isOn: $vm.nearby).tint(lime)
                .foregroundColor(JourneyVisual.primaryText)
            }
          }.padding(20).padding(.bottom, 30)
        }
      }.navigationTitle("Пошук людей".localized).navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Закрити".localized) { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Застосувати".localized) {
              Task {
                await vm.reload()
                dismiss()
              }
            }.foregroundColor(JourneyVisual.accentText)
          }
        }
        .task { await subscription.load() }
    }
  }
  private func header(_ text: String, icon: String) -> some View {
    Label(text, systemImage: icon).font(.headline).foregroundColor(JourneyVisual.primaryText)
  }
  private func filterRow(_ title: String, value: String) -> some View {
    HStack {
      Text(title)
      Spacer()
      Text(value).foregroundColor(JourneyVisual.accentText)
      Image(systemName: "chevron.down")
    }.foregroundColor(JourneyVisual.primaryText).padding()
      .background(JourneyVisual.elevatedSurface).clipShape(
      RoundedRectangle(cornerRadius: 18))
  }
  @ViewBuilder private func plusSection<Content: View>(
    _ title: String, icon: String, @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        header(title, icon: icon)
        Spacer()
        Text("PLUS").font(.caption2.bold()).foregroundColor(.black).padding(.horizontal, 9).padding(
          .vertical, 5
        ).background(lime).clipShape(Capsule())
      }
      if subscription.isPremium {
        content()
      } else {
        Button {
          dismiss()
          showPaywall = true
        } label: {
          HStack {
            Image(systemName: "lock.fill")
            Text("Відкрити розширений фільтр".localized)
            Spacer()
            Image(systemName: "arrow.right")
          }.foregroundColor(JourneyVisual.primaryText).padding()
            .background(JourneyVisual.elevatedSurface).clipShape(
            RoundedRectangle(cornerRadius: 18))
        }
      }
    }
  }
  private func chipRow(_ items: [String], selected: String?, action: @escaping (String) -> Void)
    -> some View
  {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack {
        ForEach(items, id: \.self) { item in
          Button(item) { action(item) }.font(.caption.bold()).foregroundColor(
            selected == item ? .black : JourneyVisual.primaryText
          ).padding(.horizontal, 13).frame(height: 40).background(
            selected == item ? lime : JourneyVisual.elevatedSurface
          ).clipShape(Capsule())
        }
      }
    }
  }
}

private struct SocialEventChatView: View {
  @Environment(\.dismiss) private var dismiss
  let event: SocialEvent
  let friends: [FriendConnection]
  @ObservedObject var vm: FriendNetworkViewModel
  @State private var messages: [SocialEventMessage] = []
  @State private var text = ""
  @State private var invitePicker = false
  private let lime = JourneyVisual.lime
  var body: some View {
    NavigationStack {
      ZStack {
        JourneyAmbientBackground()
        VStack(spacing: 0) {
          ScrollView {
            LazyVStack(spacing: 12) {
              ForEach(messages) { message in
                HStack {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(message.senderName).font(.caption.bold()).foregroundColor(JourneyVisual.accentText)
                    Text(message.body).foregroundColor(JourneyVisual.primaryText)
                  }.padding(12).background(JourneyVisual.elevatedSurface).clipShape(
                    RoundedRectangle(cornerRadius: 16))
                  Spacer(minLength: 45)
                }
              }
            }.padding()
          }
          HStack {
            TextField("Повідомлення групі".localized, text: $text)
              .foregroundColor(JourneyVisual.primaryText).padding(13)
              .background(JourneyVisual.elevatedSurface).clipShape(Capsule())
            Button {
              Task { await send() }
            } label: {
              Image(systemName: "arrow.up").foregroundColor(.black).frame(width: 46, height: 46)
                .background(lime).clipShape(Circle())
            }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }.padding()
        }
      }.navigationTitle(event.title).navigationBarTitleDisplayMode(.inline).toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Закрити".localized) { dismiss() } }
        ToolbarItem(placement: .primaryAction) {
          Button {
            invitePicker = true
          } label: {
            Image(systemName: "person.badge.plus")
          }
        }
      }.task {
        while !Task.isCancelled {
          await load()
          try? await Task.sleep(for: .seconds(5))
        }
      }.sheet(isPresented: $invitePicker) {
        NavigationStack {
          List(friends) { friend in
            Button(friend.otherProfile.displayName) {
              Task {
                do {
                  _ = try await FriendsAPI.invite(
                    eventID: event.id, friendID: friend.otherProfile.id)
                  invitePicker = false
                } catch { vm.error = error.localizedDescription }
              }
            }
          }.navigationTitle("Запросити друга".localized)
        }
      }
    }
  }
  private func load() async {
    do { messages = try await FriendsAPI.eventMessages(event.id) } catch {
      vm.error = error.localizedDescription
    }
  }
  private func send() async {
    let body = text
    text = ""
    do { messages.append(try await FriendsAPI.sendEventMessage(event.id, body: body)) } catch {
      vm.error = error.localizedDescription
    }
  }
}

private struct FriendProfileEditor: View {
  private enum Step: Int, CaseIterable {
    case identity, interests, languages, meetups, availability, photo, safety, preview
  }
  @Environment(\.dismiss) private var dismiss
  let profile: SocialProfile?
  @ObservedObject var vm: FriendNetworkViewModel
  @State private var d: SocialProfileDraft
  @State private var step: Step = .identity
  @State private var photoItem: PhotosPickerItem?
  @State private var photo: UIImage?
  @State private var uploading = false
  @State private var saving = false
  @State private var error: String?
  @StateObject private var locationService = LocationService()
  private let lime = JourneyVisual.lime

  init(profile: SocialProfile?, vm: FriendNetworkViewModel) {
    self.profile = profile
    self.vm = vm
    _d = State(initialValue: profile.map(SocialProfileDraft.init) ?? SocialProfileDraft())
  }

  private enum Field: Hashable { case name, city, bio }
  @FocusState private var focus: Field?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var country: ResidenceCountry { ResidenceCountry(rawValue: d.countryCode) ?? .switzerland }
  private var regions: [AdministrativeArea] { CountryCatalog.subdivisions(for: country) }
  private var regionTitle: String { country == .switzerland ? "Кантон".localized : "Регіон".localized }
  private var regionName: String {
    regions.first { $0.code == d.subdivisionCode || $0.code == d.canton }?.name ?? d.canton
  }

  var body: some View {
    ZStack {
      JourneyPageBackground()
      VStack(spacing: 0) {
        topBar
        ScrollView(showsIndicators: false) {
          VStack(alignment: .leading, spacing: 22) {
            heading
            content
              .id(step)
              // Quick fade-and-nudge: steps never sit on top of each other mid-transition.
              .transition(.asymmetric(
                insertion: .opacity.combined(with: .offset(x: 24)).animation(.easeOut(duration: 0.22).delay(0.08)),
                removal: .opacity.animation(.easeIn(duration: 0.08))))
          }
          .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 120)
        }
        .scrollDismissesKeyboard(.interactively)
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) { controls }
    .alert(
      "friends.passport.title".localized,
      isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(error ?? "")
    }
    .onChange(of: photoItem) { _, item in Task { await loadPhoto(item) } }
    .onChange(of: locationService.currentLocation) { _, location in
      d.latitude = location?.coordinate.latitude
      d.longitude = location?.coordinate.longitude
      locationService.stopLocationUpdates()
    }
  }

  // MARK: Header

  private var topBar: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Button { dismiss() } label: {
          Image(systemName: "xmark")
            .font(.system(size: 14, weight: .bold))
            .foregroundColor(JourneyVisual.primaryText)
            .frame(width: 40, height: 40)
            .background(Theme.Colors.card, in: Circle())
            .overlay(Circle().stroke(JourneyVisual.softBorder))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        .accessibilityLabel("Закрити".localized)
        Spacer()
        HStack(spacing: 6) {
          Circle().fill(lime).frame(width: 7, height: 7)
          Text("friends.passport.badge".localized)
            .font(.system(size: 11, weight: .heavy)).tracking(1.1)
            .foregroundColor(JourneyVisual.accentText)
        }
        Spacer()
        Text("\(step.rawValue + 1)/\(Step.allCases.count)")
          .font(.system(size: 13, weight: .bold, design: .rounded))
          .foregroundColor(JourneyVisual.secondaryText)
          .frame(width: 40)
      }
      // One segment per step: you can see how far it is, not just a thin percentage bar.
      HStack(spacing: 4) {
        ForEach(Step.allCases, id: \.rawValue) { item in
          Capsule()
            .fill(item.rawValue <= step.rawValue ? lime : JourneyVisual.softBorder)
            .frame(height: 5)
        }
      }
      .animation(.easeOut(duration: 0.25), value: step)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(step.rawValue + 1)/\(Step.allCases.count)")
    }
    .padding(.horizontal, 20)
    .padding(.top, 14)
    .padding(.bottom, 4)
  }

  private var heading: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(stepTitle)
        .font(.system(size: 30, weight: .bold))
        .tracking(-0.4)
        .foregroundColor(JourneyVisual.primaryText)
        .accessibilityAddTraits(.isHeader)
      Text(stepSubtitle)
        .font(.system(size: 15, weight: .medium))
        .foregroundColor(JourneyVisual.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  @ViewBuilder private var content: some View {
    switch step {
    case .identity: identity
    case .interests:
      choiceGrid(SocialInterest.allCases, selected: d.interests, title: { $0.title }, icon: { $0.icon }) {
        toggle($0, in: &d.interests)
      }
    case .languages: languages
    case .meetups:
      choiceGrid(MeetupFormat.allCases, selected: d.meetupFormats, title: { $0.title }, icon: { $0.symbol }) {
        toggle($0, in: &d.meetupFormats)
      }
    case .availability:
      choiceGrid(SocialAvailability.allCases, selected: d.availability, title: { $0.title }, icon: { $0.icon }) {
        toggle($0, in: &d.availability)
      }
    case .photo: photoStep
    case .safety: safety
    case .preview: preview
    }
  }

  // MARK: Step 1

  private var identity: some View {
    VStack(spacing: 12) {
      AuthField(
        label: "Ім’я".localized, placeholder: "Як тебе називати".localized, icon: "person.fill",
        text: $d.displayName, focus: $focus, field: .name, contentType: .givenName,
        capitalization: .words, onSubmit: { focus = .city })
      AuthField(
        label: "Місто".localized, placeholder: "Zürich, Berlin, Wien…", icon: "building.2.fill",
        text: $d.city, focus: $focus, field: .city, contentType: .addressCity,
        capitalization: .words, onSubmit: { focus = .bio })

      HStack(spacing: 12) {
        Menu {
          ForEach(regions) { area in
            Button("\(area.name) · \(shortCode(area.code))") {
              d.subdivisionCode = area.code
              // Swiss codes are bare (ZH); German and Austrian ones keep the country prefix (DE-BE),
              // so "BE" never reads as the canton of Bern.
              d.canton = area.code
            }
          }
        } label: {
          pickerTile(icon: "mappin.and.ellipse", title: regionTitle, value: regionName)
        }
        Menu {
          Button("Не вказувати".localized) { d.ageBand = nil }
          ForEach(SocialAgeBand.allCases) { band in
            Button(band.rawValue.replacingOccurrences(of: "-", with: "–")) { d.ageBand = band.rawValue }
          }
        } label: {
          pickerTile(
            icon: "birthday.cake.fill", title: "Вікова група".localized,
            value: d.ageBand?.replacingOccurrences(of: "-", with: "–") ?? "Не вказано".localized)
        }
      }

      arrivalYearRow

      bioField

      locationRow
    }
  }

  private func shortCode(_ code: String) -> String {
    code.split(separator: "-").last.map(String.init) ?? code
  }

  private func pickerTile(icon: String, title: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        iconChip(icon)
        Spacer()
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 11, weight: .bold))
          .foregroundColor(JourneyVisual.secondaryText)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.system(size: 11, weight: .semibold))
          .foregroundColor(JourneyVisual.secondaryText)
        Text(value)
          .font(.system(size: 16, weight: .bold))
          .foregroundColor(JourneyVisual.primaryText)
          .lineLimit(1).minimumScaleFactor(0.75)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.softBorder))
  }

  private var arrivalYear: Int { d.arrivalYear ?? Calendar.current.component(.year, from: Date()) }

  private var arrivalYearRow: some View {
    let current = Calendar.current.component(.year, from: Date())
    return HStack(spacing: 12) {
      iconChip("airplane.arrival")
      VStack(alignment: .leading, spacing: 2) {
        Text("Рік переїзду".localized)
          .font(.system(size: 11, weight: .semibold))
          .foregroundColor(JourneyVisual.secondaryText)
        Text(String(arrivalYear))
          .font(.system(size: 18, weight: .bold, design: .rounded))
          .foregroundColor(JourneyVisual.primaryText)
          .contentTransition(.numericText())
      }
      Spacer()
      roundStep("minus", enabled: arrivalYear > 1950) { d.arrivalYear = arrivalYear - 1 }
      roundStep("plus", enabled: arrivalYear < current) { d.arrivalYear = arrivalYear + 1 }
    }
    .padding(12)
    .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.softBorder))
    .animation(.snappy, value: arrivalYear)
    .accessibilityElement(children: .combine)
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: if arrivalYear < current { d.arrivalYear = arrivalYear + 1 }
      case .decrement: if arrivalYear > 1950 { d.arrivalYear = arrivalYear - 1 }
      @unknown default: break
      }
    }
  }

  private func roundStep(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon)
        .font(.system(size: 14, weight: .bold))
        .foregroundColor(enabled ? JourneyVisual.primaryText : JourneyVisual.secondaryText.opacity(0.4))
        .frame(width: 38, height: 38)
        .background(JourneyVisual.softSurface, in: Circle())
    }
    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.9, hapticStyle: .light))
    .disabled(!enabled)
  }

  private static let bioMinimum = 30

  private var bioField: some View {
    let count = d.bio.trimmingCharacters(in: .whitespacesAndNewlines).count
    let done = count >= Self.bioMinimum
    let focused = focus == .bio
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Про себе".localized)
          .font(.system(size: 11, weight: .semibold))
          .foregroundColor(focused ? JourneyVisual.accentText : JourneyVisual.secondaryText)
        Spacer()
        HStack(spacing: 4) {
          if done { Image(systemName: "checkmark.circle.fill") }
          Text("\(min(count, Self.bioMinimum))/\(Self.bioMinimum)")
        }
        .font(.system(size: 11, weight: .bold, design: .rounded))
        .foregroundColor(done ? JourneyVisual.accentStrong : JourneyVisual.secondaryText)
      }
      TextField(
        "",
        text: $d.bio,
        prompt: Text("Що любиш, чим займаєшся, кого шукаєш…".localized)
          .foregroundColor(JourneyVisual.secondaryText.opacity(0.7)),
        axis: .vertical
      )
      .lineLimit(3...6)
      .font(.system(size: 16))
      .foregroundColor(JourneyVisual.primaryText)
      .focused($focus, equals: .bio)
      // Fill line: shows how close the text is to the minimum without nagging.
      GeometryReader { g in
        ZStack(alignment: .leading) {
          Capsule().fill(JourneyVisual.softBorder)
          Capsule().fill(done ? JourneyVisual.accentStrong : lime)
            .frame(width: g.size.width * min(1, CGFloat(count) / CGFloat(Self.bioMinimum)))
        }
      }
      .frame(height: 3)
      .animation(.easeOut(duration: 0.2), value: count)
    }
    .padding(14)
    .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .strokeBorder(focused ? JourneyVisual.accentStrong : JourneyVisual.softBorder, lineWidth: focused ? 1.5 : 1))
    .contentShape(Rectangle())
    .onTapGesture { focus = .bio }
  }

  private var locationRow: some View {
    let added = locationService.currentLocation != nil
    return Button {
      locationService.requestLocationPermission()
      locationService.startLocationUpdates()
    } label: {
      HStack(spacing: 12) {
        iconChip(added ? "checkmark" : "location.fill", active: added)
        VStack(alignment: .leading, spacing: 2) {
          Text(added ? "Локацію додано".localized : "Додати приблизну локацію".localized)
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(JourneyVisual.primaryText)
          Text("Радіус пошуку можна увімкнути після дозволу геолокації. Точні координати іншим не показуються.".localized)
            .font(.system(size: 12))
            .foregroundColor(JourneyVisual.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
        }
        Spacer(minLength: 0)
      }
      .padding(12)
      .background(
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .strokeBorder(JourneyVisual.softBorder, style: StrokeStyle(lineWidth: 1, dash: added ? [] : [5, 4])))
    }
    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
    .disabled(added)
  }

  private func iconChip(_ icon: String, active: Bool = false) -> some View {
    Image(systemName: icon)
      .font(.system(size: 14, weight: .semibold))
      .foregroundColor(active ? .black : JourneyVisual.accentText)
      .frame(width: 36, height: 36)
      .background(active ? lime : JourneyVisual.softSurface, in: Circle())
  }

  // MARK: Steps 2–5

  private var languages: some View {
    let codes = ["UK", "DE", "EN", "FR", "IT", "RU"]
    return choiceGrid(
      codes.map(LanguageChoice.init), selected: d.languages.map(LanguageChoice.init),
      title: { choice in
        AppLanguage.current.locale.localizedString(forLanguageCode: choice.id.lowercased())?
          .capitalized(with: AppLanguage.current.locale) ?? choice.id
      },
      icon: { _ in "character.bubble.fill" },
      monogram: { $0.id }
    ) { choice in
      toggle(choice.id, in: &d.languages)
    }
  }

  private struct LanguageChoice: Identifiable, Equatable {
    let id: String
    init(_ id: String) { self.id = id }
  }

  private func choiceGrid<T: Identifiable & Equatable>(
    _ items: [T], selected: [T], title: @escaping (T) -> String,
    icon: @escaping (T) -> String, monogram: ((T) -> String)? = nil, action: @escaping (T) -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
        ForEach(items) { item in
          let active = selected.contains(item)
          Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) { action(item) }
          } label: {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Group {
                  if let monogram {
                    Text(monogram(item)).font(.system(size: 13, weight: .heavy, design: .rounded))
                  } else {
                    Image(systemName: icon(item)).font(.system(size: 16, weight: .semibold))
                  }
                }
                .foregroundColor(active ? lime : JourneyVisual.accentText)
                .frame(width: 38, height: 38)
                .background(active ? Color.black : JourneyVisual.softSurface, in: Circle())
                Spacer()
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                  .font(.system(size: 20, weight: .semibold))
                  .foregroundColor(active ? .black : JourneyVisual.softBorder)
              }
              Text(title(item))
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(active ? .black : JourneyVisual.primaryText)
                .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(active ? lime : Theme.Colors.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(active ? JourneyVisual.accentStrong.opacity(0.4) : JourneyVisual.softBorder))
            .shadow(color: active ? lime.opacity(0.35) : .clear, radius: 10, y: 4)
          }
          .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
          .accessibilityAddTraits(active ? .isSelected : [])
        }
      }
      Text("Обрано: %@".localized(with: "\(selected.count)"))
        .font(.system(size: 12, weight: .semibold))
        .foregroundColor(JourneyVisual.secondaryText)
    }
  }

  // MARK: Steps 6–8

  private var photoStep: some View {
    VStack(spacing: 18) {
      PhotosPicker(selection: $photoItem, matching: .images) {
        ZStack {
          RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(Theme.Colors.card)
          if let photo {
            Image(uiImage: photo).resizable().scaledToFill()
              .frame(maxWidth: .infinity).frame(height: 320)
              .cropped(to: RoundedRectangle(cornerRadius: 28, style: .continuous))
          } else {
            VStack(spacing: 12) {
              Image(systemName: "camera.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundColor(.black)
                .frame(width: 70, height: 70)
                .background(lime, in: Circle())
              Text("Додати фото".localized)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
              Text("Портрет при денному світлі працює найкраще".localized)
                .font(.system(size: 13))
                .foregroundColor(JourneyVisual.secondaryText)
            }
          }
        }
        .frame(height: 320)
        .overlay(
          RoundedRectangle(cornerRadius: 28, style: .continuous)
            .strokeBorder(photo == nil ? JourneyVisual.softBorder : .clear, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
        .overlay(alignment: .bottomTrailing) {
          if photo != nil {
            Label("Замінити фото".localized, systemImage: "arrow.triangle.2.circlepath")
              .font(.system(size: 13, weight: .bold))
              .foregroundColor(JourneyVisual.primaryText)
              .padding(.horizontal, 12).frame(height: 34)
              .background(Theme.Colors.card.opacity(0.94), in: Capsule())
              .padding(12)
          }
        }
      }
      .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
      Label("Фото перевіряється разом з описом. Контакти та документи на фото заборонені.".localized, systemImage: "checkmark.shield.fill")
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(JourneyVisual.secondaryText)
    }
  }

  private var safety: some View {
    VStack(spacing: 10) {
      safetyToggle("Показувати профіль".localized, "Профіль бере участь у пошуку".localized, icon: "eye.fill", value: $d.isVisible)
      safetyToggle("Відкритий до знайомств".localized, "Інші можуть надіслати запит".localized, icon: "person.badge.plus", value: $d.openToFriends)
      safetyToggle(
        "Правила спільноти".localized, "Без продажів, переслідувань та небезпечних зустрічей".localized,
        icon: "checkmark.shield.fill", value: $d.guidelinesAccepted)
      Label("Контакти не публікуються. Точна геолокація не показується іншим.".localized, systemImage: "lock.fill")
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(JourneyVisual.secondaryText)
        .padding(.top, 6)
    }
  }

  private func safetyToggle(_ title: String, _ subtitle: String, icon: String, value: Binding<Bool>) -> some View {
    HStack(spacing: 12) {
      iconChip(icon, active: value.wrappedValue)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 15, weight: .bold)).foregroundColor(JourneyVisual.primaryText)
        Text(subtitle).font(.system(size: 12)).foregroundColor(JourneyVisual.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 8)
      Toggle("", isOn: value).labelsHidden().tint(JourneyVisual.accentStrong)
    }
    .padding(12)
    .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.softBorder))
    .animation(.easeOut(duration: 0.18), value: value.wrappedValue)
  }

  /// The same card other people will swipe, so the preview is honest.
  private var preview: some View {
    VStack(alignment: .leading, spacing: 14) {
      ZStack(alignment: .bottomLeading) {
        Group {
          if let photo {
            Image(uiImage: photo).resizable().scaledToFill()
          } else {
            ZStack {
              LinearGradient(colors: [lime.opacity(0.85), JourneyVisual.accentStrong.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing)
              Text(initials.isEmpty ? "?" : initials)
                .font(.system(size: 96, weight: .black))
                .foregroundColor(.black.opacity(0.75))
                .offset(y: -40)
            }
          }
        }
        .frame(maxWidth: .infinity).frame(height: 420)
        .cropped()
        LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
        VStack(alignment: .leading, spacing: 8) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(d.displayName.isEmpty ? "—" : d.displayName)
              .font(.system(size: 30, weight: .bold)).tracking(-0.4)
            if let age = d.ageBand {
              Text(age.replacingOccurrences(of: "-", with: "–"))
                .font(.system(size: 20, weight: .medium)).opacity(0.82)
            }
          }
          Label("\(d.city) · \(regionName)", systemImage: "mappin")
            .font(.system(size: 13, weight: .semibold)).opacity(0.85)
          Text(d.bio)
            .font(.system(size: 14, weight: .medium)).opacity(0.85)
            .lineLimit(2)
          HStack(spacing: 6) {
            ForEach(Array(d.interests.prefix(3))) { i in
              Label(i.title, systemImage: i.icon)
                .font(.system(size: 12, weight: .bold)).foregroundColor(.black)
                .lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, 10).frame(height: 30)
                .background(lime, in: Capsule())
            }
          }
        }
        .foregroundColor(.white)
        .padding(18)
      }
      .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
      .shadow(color: .black.opacity(0.18), radius: 18, y: 10)

      Label("Профіль буде надіслано на перевірку адміністратору".localized, systemImage: "shield.lefthalf.filled")
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(JourneyVisual.secondaryText)
    }
  }

  // MARK: Controls

  private var controls: some View {
    HStack(spacing: 10) {
      if step != .identity {
        Button {
          focus = nil
          withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86)) {
            step = Step(rawValue: step.rawValue - 1)!
          }
        } label: {
          Image(systemName: "arrow.left")
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(JourneyVisual.primaryText)
            .frame(width: 56, height: 56)
            .background(Theme.Colors.card, in: Circle())
            .overlay(Circle().stroke(JourneyVisual.softBorder))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        .accessibilityLabel("common.back".localized)
      }
      AuthPrimaryButton(
        title: step == .preview ? "Опублікувати профіль".localized : "Продовжити".localized,
        isLoading: saving || uploading,
        isEnabled: canContinue,
        identifier: "friends.passport.next"
      ) {
        focus = nil
        advance()
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 10)
    .padding(.bottom, 6)
    .background(.ultraThinMaterial)
  }

  private var canContinue: Bool {
    switch step {
    case .identity: return d.displayName.count >= 2 && d.city.count >= 2 && d.bio.count >= 30
    case .interests: return d.interests.count >= 2
    case .languages: return !d.languages.isEmpty
    case .meetups: return !d.meetupFormats.isEmpty
    case .availability: return !d.availability.isEmpty
    case .safety: return d.guidelinesAccepted
    default: return true
    }
  }
  private var stepTitle: String {
    [
      "Хто ти".localized, "Твої інтереси".localized, "Мови спілкування".localized, "Як зустрічаємось".localized, "Коли ти вільний".localized,
      "Твоє фото".localized, "Безпека".localized, "Перевір профіль".localized,
    ][step.rawValue]
  }
  private var stepSubtitle: String {
    [
      "Створимо основу social passport.".localized, "Обери мінімум дві теми.".localized,
      "Вкажи мови для комфортного спілкування.".localized, "Обери один або кілька форматів.".localized,
      "Допоможи знайти зручний час.".localized, "Живе фото підвищує довіру.".localized,
      "Ти контролюєш видимість і контакти.".localized, "Так тебе побачать інші люди.".localized,
    ][step.rawValue]
  }
  private var initials: String {
    d.displayName.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
      .uppercased()
  }

  private func advance() {
    if step == .preview {
      Task { await save() }
    } else if let next = Step(rawValue: step.rawValue + 1) {
      withAnimation { step = next }
    }
  }
  private func save() async {
    saving = true
    error = nil
    vm.error = nil
    defer { saving = false }
    do {
      if let photo, d.avatarURL.isEmpty {
        uploading = true
        defer { uploading = false }
        if let data = photo.businessResized(maxSide: 1800).jpegData(compressionQuality: 0.82) {
          d.avatarURL = try await APIClient.uploadMarketplaceImage(
            data: data, filename: "social-\(UUID().uuidString).jpg")
        }
      }
      if await vm.save(d) {
        dismiss()
      } else {
        error = vm.error ?? "Профіль не опубліковано. Дані збережені на екрані — перевір причину та спробуй ще раз.".localized
        vm.error = nil
      }
    } catch { self.error = error.localizedDescription }
  }
  private func loadPhoto(_ item: PhotosPickerItem?) async {
    guard let data = try? await item?.loadTransferable(type: Data.self),
      let image = UIImage(data: data)
    else { return }
    photo = image
  }
  private func toggle<T: Equatable>(_ item: T, in items: inout [T]) {
    if let i = items.firstIndex(of: item) { items.remove(at: i) } else { items.append(item) }
  }
}

private extension MeetupFormat {
  var symbol: String {
    switch self {
    case .coffee: return "cup.and.saucer.fill"
    case .walk: return "figure.walk"
    case .activity: return "figure.run"
    case .event: return "ticket.fill"
    case .online: return "video.fill"
    case .family: return "figure.2.and.child.holdinghands"
    }
  }
}
