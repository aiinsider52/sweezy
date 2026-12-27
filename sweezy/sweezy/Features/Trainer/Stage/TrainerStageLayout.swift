import CoreGraphics

/// How much of the page belongs to the partner. When space gets tight, the picture gives way, never the text.
enum TrainerStageSize: Int, CaseIterable {
    case full, compact, strip
}

/// Everything the size depends on.
struct TrainerStageInput: Equatable {
    /// The whole screen, with its safe areas.
    var screen: CGSize
    var safeTop: CGFloat
    var safeBottom: CGFloat
    /// The black panel without the safe area below it.
    var panel: CGFloat = 180
    /// With the safe area below it, 0 while it is closed.
    var keyboard: CGFloat = 0
    var phase = TrainerConversation.Phase.ready
    /// A photo has nobody in it who needs the height.
    var hasArt = true
    /// Where the middle of the head is in the picture of the partner, 0 to 1.
    var headX: CGFloat = 0.5
    var isLargeText = false
    var answersByKeyboard = false
    /// The last answer had a correction.
    var hasCorrection = false
    var hasNotice = false
    /// "Repeat it" is open.
    var isPractising = false
    var hasScrolledUp = false
}

/// All frames of the stage. Pure numbers, the origin is the top left corner of the screen.
struct TrainerStageLayout: Equatable {
    /// How far the sheet with the messages lies on the stage.
    static let overlap: CGFloat = 24
    static let button: CGFloat = 46
    static let margin: CGFloat = 16
    static let gap: CGFloat = 10
    /// The desk picture beside a partner of 267 points, with the flowers and the cup that stand on it.
    static let deskSize = CGSize(width: 500, height: 170)
    /// The far edge of the desk in that picture, 0 to 1 from the top.
    static let deskPicture: CGFloat = 80 / 170
    /// The rim of the cup in the oak desk picture, 0 to 1. The steam begins there.
    static let cup = CGPoint(x: 0.276, y: 0.405)
    /// A photo is at most this high below the clock.
    static let highestPhoto: CGFloat = 180

    let size: TrainerStageSize
    let height: CGFloat
    /// The square with the partner. Empty in the strip.
    let partner: CGRect
    let desk: CGRect
    /// Without room for the desk only head and shoulders are there.
    let showsDesk: Bool
    var deskEdge: CGFloat { partner.minY + 0.715 * partner.height }
    /// 48 x 44 points above the cup beside a partner of 267.
    var steam: CGRect {
        let scale = desk.width / 500, size = CGSize(width: 48 * scale, height: 44 * scale)
        return CGRect(x: desk.minX + Self.cup.x * desk.width - size.width / 2, y: desk.minY + Self.cup.y * desk.height - size.height, width: size.width, height: size.height)
    }
    /// The object with its ring. In the strip the round face.
    let gift: CGRect
    let close: CGRect
    let voice: CGRect

    init(_ input: TrainerStageInput, size: TrainerStageSize) {
        let width = input.screen.width
        self.size = size
        let height = Self.height(input, size)
        self.height = height
        let buttonTop = input.safeTop + 6
        close = CGRect(x: Self.margin, y: buttonTop, width: Self.button, height: Self.button)
        voice = CGRect(x: width - Self.margin - Self.button, y: buttonTop, width: Self.button, height: Self.button)

        guard size != .strip else {
            partner = .zero
            desk = .zero
            showsDesk = false
            gift = CGRect(x: close.maxX + Self.gap, y: buttonTop + 1, width: 44, height: 44)
            return
        }
        let isLow = !input.isTall && size == .compact
        let side = isLow ? 200 : max((height - input.safeTop - 6) / 0.95, 0)
        let middle = width / 2 - 10
        let top = isLow ? input.safeTop - 4 : height - side
        partner = CGRect(x: middle - input.headX * side, y: top, width: side, height: side)
        showsDesk = !isLow
        let scale = max(side / 267, (width + 16) / 500)
        desk = CGRect(x: width / 2 - 250 * scale, y: top + 0.715 * side - Self.deskPicture * Self.deskSize.height * scale,
                      width: Self.deskSize.width * scale, height: Self.deskSize.height * scale)

        let gift: CGFloat = size == .compact ? (isLow ? 52 : 60) : input.isWide ? 104 : input.isTall ? (0.208 * width).rounded() : 60
        // On a low screen it would lie under the voice button, so it stands beside it.
        let centre = isLow ? voice.minX - 10 - gift / 2 : min(width - 20 - gift / 2, middle + 0.62 * side)
        self.gift = CGRect(x: centre - gift / 2, y: height - 32 - gift, width: gift, height: gift)
    }

    /// What is left for the messages.
    static func text(_ input: TrainerStageInput, _ size: TrainerStageSize) -> CGFloat {
        let covered = input.panel + max(input.keyboard, input.safeBottom)
        return input.screen.height - height(input, size) + (size == .strip ? 0 : overlap) - covered
    }

    static func height(_ input: TrainerStageInput, _ size: TrainerStageSize) -> CGFloat {
        let height: CGFloat
        switch size {
        case .full:
            height = min(0.8 * input.screen.width, input.screen.height - (180 + input.safeBottom) - 280, input.isWide ? 400 : 340)
        case .compact:
            height = input.safeTop + (input.isTall ? 170 : 132)
        case .strip:
            return (input.safeTop + 64).rounded()
        }
        return max(input.hasArt ? height : min(height, input.safeTop + highestPhoto), 0).rounded()
    }

    /// The first size that leaves enough text wins.
    static func size(_ input: TrainerStageInput, now: TrainerStageSize) -> TrainerStageSize {
        // The keyboard is gone at the end, so the partner may come back for the goodbye.
        if input.isLargeText || input.phase == .typing || (input.answersByKeyboard && input.phase != .finished) { return .strip }
        let least = input.hasNotice || input.isPractising || input.hasScrolledUp ? TrainerStageSize.compact : .full
        let needed: CGFloat
        switch input.phase {
        case .listening, .reviewing, .sending: needed = 150
        default: needed = 200
        }
        var size = TrainerStageSize.allCases.first { $0.rawValue >= least.rawValue && text(input, $0) >= needed } ?? .strip
        if input.hasCorrection, size == .full, text(input, .full) < 400 { size = .compact }
        // Whoever is corrected every time keeps the partner, as long as one bubble can be read.
        if input.hasCorrection || input.isPractising, size == .strip, text(input, .compact) >= 110 { size = .compact }
        // Nothing jumps up while somebody is speaking.
        if input.phase == .listening, size.rawValue < now.rawValue { return now }
        return size
    }
}

private extension TrainerStageInput {
    var isTall: Bool { screen.height >= 800 }
    var isWide: Bool { screen.width >= 600 }
}
