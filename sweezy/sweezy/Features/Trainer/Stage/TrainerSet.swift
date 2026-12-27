import SwiftUI

enum TrainerPerson: String, Codable, CaseIterable {
    case klara, jonas

    /// The face follows the voice.
    static func of(_ gender: SpeechVoice.Gender) -> TrainerPerson { gender == .male ? .jonas : .klara }
}

/// Where the face is in the picture, 0 to 1 from the top left corner. `scripts/build_trainer_rig.py` will measure it.
struct TrainerRig: Codable, Equatable {
    struct Box: Codable, Equatable {
        var x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat
    }

    var pivot = CGPoint(x: 0.5, y: 0.52)
    /// Full movement above the first height, none below the second.
    var bendTop: CGFloat = 0.48
    var bendBottom: CGFloat = 0.64
    var eyes = Box(x: 0.375, y: 0.245, width: 0.25, height: 0.07)
    var mouth = Box(x: 0.41, y: 0.35, width: 0.18, height: 0.095)
    var smile = Box(x: 0.38, y: 0.33, width: 0.24, height: 0.115)
    /// Patches that could not be made, for example `mouth-round`.
    var missing: Set<String> = []

    /// The square around the head for the round picture in the strip. The eyes are its middle, the distance to the mouth gives its size.
    var head: Box {
        let middle = CGPoint(x: eyes.x + eyes.width / 2, y: eyes.y + eyes.height / 2)
        let side = 4.255 * (mouth.y + mouth.height / 2 - middle.y)
        return Box(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)
    }

    /// Only what can really be shown. Mouth and eyes smile together or not at all.
    func shown(_ pose: TrainerPose) -> (mouth: TrainerMouthShape, eyes: TrainerEyes, extraTilt: Double) {
        func has(_ part: String) -> Bool { !missing.contains(part) }
        let smiles = has("mouth-smile") && has("eyes-smile")
        var mouth = pose.mouth, eyes = pose.eyes, tilt = 0.0
        if mouth == .smile, !smiles { mouth = .rest }
        if eyes == .smile, !smiles { eyes = .open }
        if mouth == .round || mouth == .open, !has("mouth-\(mouth.rawValue)") { mouth = .narrow }
        if mouth == .narrow, !has("mouth-narrow") { mouth = .rest }
        if eyes == .down, !has("eyes-down") {
            eyes = .shut
            tilt = 0.6
        }
        if eyes == .shut, !has("eyes-shut") { eyes = .open }
        return (mouth, eyes, tilt)
    }

    /// The measured places of everybody whose pictures are in the app.
    static let all: [String: TrainerRig] = {
        guard let url = Bundle.main.url(forResource: "trainer_rig", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: TrainerRig].self, from: data)) ?? [:]
    }()
}

/// Where the pictures of the stage come from. A test can bring its own.
enum TrainerArt {
    static var own: [String: UIImage] = [:]
    static func image(_ name: String) -> UIImage? { own[name] ?? UIImage(named: name) }
}

/// Room, desk and object of one scene.
struct TrainerSet: Equatable {
    /// What a living stage needs. All of it, or the photo stays.
    struct Art: Equatable {
        let person: TrainerPerson
        let rig: TrainerRig
        let room: String
        let desk: String
        let hasSteam: Bool
        /// A still picture without people, already out of focus, as long as there is no room made for the stage.
        var isPhoto = false

        var base: String { "trainer-\(person.rawValue)-base" }
        func patch(_ part: String) -> String { "trainer-\(person.rawValue)-\(part)" }
    }

    let scene: TrainerScene
    /// Stands on a lime disc as long as there is no picture of the object.
    let symbol: String
    let gift: String?
    let art: Art?

    init(scene: TrainerScene, gender: SpeechVoice.Gender = .unspecified, rigs: [String: TrainerRig] = TrainerRig.all,
         has: (String) -> Bool = { TrainerArt.image($0) != nil }) {
        self.scene = scene
        symbol = Self.symbol(scene)
        let gift = "trainer-gift-\(scene.rawValue)"
        self.gift = has(gift) ? gift : nil
        // Without a picture of the right person the other one speaks, not nobody.
        let wanted = TrainerPerson.of(gender)
        let person = [wanted, wanted == .klara ? .jonas : .klara].first { rigs[$0.rawValue] != nil && has("trainer-\($0.rawValue)-base") }
        let own = "trainer-room-\(scene.rawValue)", hasOwn = has(own), room = hasOwn ? own : "trainer-view-\(scene.rawValue)"
        if let person, let rig = rigs[person.rawValue], let desk = Self.desk(scene), has(room), has("trainer-desk-\(desk)") {
            art = Art(person: person, rig: rig, room: room, desk: "trainer-desk-\(desk)", hasSteam: true, isPhoto: !hasOwn)
        } else {
            art = nil
        }
    }

    static func symbol(_ scene: TrainerScene) -> String {
        switch scene {
        case .doctor: return "cross.case.fill"
        case .landlord: return "key.fill"
        case .office: return "building.columns.fill"
        case .work: return "hammer.fill"
        case .shop: return "bag.fill"
        case .school: return "book.fill"
        case .phone: return "phone.fill"
        case .interview: return "briefcase.fill"
        }
    }

    /// On the phone nobody shares a desk.
    private static func desk(_ scene: TrainerScene) -> String? {
        switch scene {
        case .interview: return "oak"
        case .doctor, .office, .work, .landlord, .shop, .school: return "wood"
        case .phone: return nil
        }
    }
}
