import SwiftUI

/// The filter as a wheel under the right thumb: turn it, and the map follows.
/// Only the wheel redraws while it turns; the map is told once the wheel has settled on a need.
struct MapNeedWheel: View {
    let needs: [MapNeed]
    let stats: [MapNeed: MapNeedStat]
    let need: MapNeed
    let onTurn: (MapNeed) -> Void
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Position in steps; it runs on without end, `needs` repeats under it.
    @State private var position: Double
    @State private var dragStart: Double?
    @State private var lastStep: Int
    @State private var isOut = true
    @State private var report: Task<Void, Never>?

    private static let discRadius: CGFloat = 253
    private static let trackRadius: CGFloat = 212
    /// The centre lies outside the screen, so only an arc shows.
    private static let centerOutside: CGFloat = 155
    private static let stepAngle = 19.0
    private static let dragPerStep: CGFloat = 56
    static let height: CGFloat = 430

    init(needs: [MapNeed], stats: [MapNeed: MapNeedStat], need: MapNeed, onTurn: @escaping (MapNeed) -> Void, onClose: @escaping () -> Void) {
        self.needs = needs
        self.stats = stats
        self.need = need
        self.onTurn = onTurn
        self.onClose = onClose
        let start = needs.firstIndex(of: need) ?? 0
        _position = State(initialValue: Double(start))
        _lastStep = State(initialValue: start)
    }

    /// With only a few needs the same one would show twice at once, so the wheel then stops at its ends.
    private var runsOn: Bool { needs.count >= 6 }

    private func need(at step: Int) -> MapNeed {
        let count = needs.count
        return needs[((step % count) + count) % count]
    }

    private var visibleSteps: [Int] {
        let middle = Int(position.rounded())
        let steps = Array((middle - 3)...(middle + 3))
        return runsOn ? steps : steps.filter(needs.indices.contains)
    }

    var body: some View {
        GeometryReader { geometry in
            let center = CGPoint(x: geometry.size.width + Self.centerOutside, y: geometry.size.height / 2)
            ZStack(alignment: .topTrailing) {
                disc(center: center)
                ForEach(visibleSteps, id: \.self) { step in
                    stop(step, center: center, width: geometry.size.width)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .gesture(turn)
        }
        .frame(height: Self.height)
        .offset(x: isOut && !reduceMotion ? 260 : 0)
        .rotationEffect(.degrees(isOut && !reduceMotion ? -26 : 0), anchor: UnitPoint(x: 1.4, y: 0.5))
        .opacity(isOut ? 0 : 1)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.8)) { isOut = false }
        }
        .onDisappear { report?.cancel() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.wheel")
    }

    private func disc(center: CGPoint) -> some View {
        Circle()
            .fill(JourneyVisual.chrome)
            .shadow(color: .black.opacity(0.16), radius: 22, y: 8)
            .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
            .frame(width: Self.discRadius * 2, height: Self.discRadius * 2)
            .position(center)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func stop(_ step: Int, center: CGPoint, width: CGFloat) -> some View {
        let item = need(at: step)
        let distance = Double(step) - position
        let angle = distance * Self.stepAngle * .pi / 180
        let x = center.x - Self.trackRadius * cos(angle)
        let y = center.y + Self.trackRadius * sin(angle)
        let closeness = max(0, 1 - abs(distance))
        let isChosen = abs(distance) < 0.5
        let size = 48 + 16 * closeness

        HStack(spacing: 8) {
            label(item, isChosen: isChosen)
            ZStack {
                Circle().fill(isChosen ? JourneyVisual.lime : item.swatch.fill)
                Image(systemName: item.symbol)
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(isChosen ? Color.black : item.swatch.ink)
            }
            .frame(width: size, height: size)
        }
        .fixedSize()
        .frame(height: 64)
        // The label turns and taps like the symbol beside it; the map between the labels stays free.
        .contentShape(Rectangle())
        .offset(x: -(width - x - size / 2), y: y - 32)
        .opacity(abs(distance) > 2.6 ? 0 : 1)
        .onTapGesture { isChosen ? onClose() : go(to: Double(step)) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(count(item))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(isChosen ? "map.wheel.done_hint".localized : "")
        .accessibilityIdentifier("map.need.\(item.rawValue)")
        .accessibilityAdjustableAction { direction in
            go(to: position.rounded() + (direction == .increment ? 1 : -1))
        }
    }

    @ViewBuilder
    private func label(_ item: MapNeed, isChosen: Bool) -> some View {
        if isChosen {
            VStack(alignment: .trailing, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 19, weight: .heavy))
                    .foregroundStyle(.white)
                Text(count(item))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(JourneyVisual.lime)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Color(MapPinArt.ink), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            Text(item.title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(JourneyVisual.primaryText)
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background(JourneyVisual.chrome, in: Capsule())
                .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
                .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
        }
    }

    private func count(_ item: MapNeed) -> String {
        let stat = stats[item] ?? MapNeedStat()
        if stat.nearby > 0 { return MapWords.places(stat.nearby) }
        guard let nearest = stat.nearest else { return "map.wheel.nothing".localized }
        return "map.wheel.nearest".localized(with: MapWords.distance(nearest))
    }

    // MARK: Turning

    private var turn: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                let start = dragStart ?? position
                if dragStart == nil { dragStart = start }
                move(to: limited(start - value.translation.height / Self.dragPerStep))
            }
            .onEnded { value in
                let start = dragStart ?? position
                dragStart = nil
                let far = start - value.predictedEndTranslation.height / Self.dragPerStep
                // A flick runs on a little, never past three needs.
                go(to: limited(min(max(far, position - 3), position + 3)).rounded())
            }
    }

    private func limited(_ value: Double) -> Double {
        runsOn ? value : min(max(value, 0), Double(needs.count - 1))
    }

    private func go(to target: Double) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
            move(to: limited(target))
        }
    }

    private func move(to value: Double) {
        position = value
        let step = Int(value.rounded())
        guard step != lastStep else { return }
        lastStep = step
        UISelectionFeedbackGenerator().selectionChanged()
        report?.cancel()
        let settled = need(at: step)
        report = Task {
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            onTurn(settled)
        }
    }
}
