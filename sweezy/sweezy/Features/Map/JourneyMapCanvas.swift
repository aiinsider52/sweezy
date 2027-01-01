import MapKit
import SwiftUI

/// One pin on the map: a place, a Swiss highlight or a Christmas market.
struct MapPin: Identifiable, Equatable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let title: String
    let style: MapPinStyle
    var isSponsored = false

    static func == (lhs: MapPin, rhs: MapPin) -> Bool {
        lhs.id == rhs.id && lhs.style == rhs.style && lhs.title == rhs.title && lhs.isSponsored == rhs.isSponsored
            && lhs.coordinate.latitude == rhs.coordinate.latitude && lhs.coordinate.longitude == rhs.coordinate.longitude
    }
}

/// One request to move the map. A new value moves it once; the same value is ignored.
struct MapCameraMove: Equatable {
    enum Goal {
        /// Centre on a point and show `radius` metres above and below it.
        case around(CLLocationCoordinate2D, radius: CLLocationDistance)
        /// Show all of these points.
        case fit([CLLocationCoordinate2D], minimumRadius: CLLocationDistance)
        /// Move only if the point is hidden, keeping the zoom.
        case reveal(CLLocationCoordinate2D)
    }

    let id = UUID()
    let goal: Goal
    var animated = true

    static func == (lhs: MapCameraMove, rhs: MapCameraMove) -> Bool { lhs.id == rhs.id }
}

/// The live map. `MKMapView` reuses pin views and groups close ones by itself, which keeps hundreds of
/// places smooth; the SwiftUI map rebuilt every pin on every frame of a pan.
struct JourneyMapCanvas: UIViewRepresentable {
    let pins: [MapPin]
    let chosenID: String?
    let showsNames: Bool
    let showsPerson: Bool
    let isWinter: Bool
    let route: MKPolyline?
    let move: MapCameraMove?
    /// Space covered by the controls, so pins and Apple's legal line stay visible.
    let covered: UIEdgeInsets
    let onChoose: (String) -> Void
    let onTapEmpty: () -> Void
    /// Called when the map comes to rest after the person moved it.
    let onSettle: (MKMapRect) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        // Apple's shops and cafés drown out the help points; keep what someone new may need in a hurry.
        style.pointOfInterestFilter = MKPointOfInterestFilter(including: [.hospital, .pharmacy, .police, .publicTransport])
        style.showsTraffic = false
        map.preferredConfiguration = style
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsCompass = false
        map.register(MapPinView.self, forAnnotationViewWithReuseIdentifier: MapPinView.reuseID)
        map.register(MapRingView.self, forAnnotationViewWithReuseIdentifier: MapRingView.reuseID)
        map.register(MapPersonView.self, forAnnotationViewWithReuseIdentifier: MapPersonView.reuseID)
        map.register(MapPersonTagView.self, forAnnotationViewWithReuseIdentifier: MapPersonTagView.reuseID)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        // Only a finger on the map counts as "the person moved it": MapKit also reports its own moves,
        // for example the first layout or new margins.
        let zoom = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handled(_:)))
        zoom.numberOfTapsRequired = 2
        tap.require(toFail: zoom)
        let hands: [UIGestureRecognizer] = [
            zoom,
            UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handled(_:))),
            UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handled(_:)))
        ]
        for hand in hands {
            hand.cancelsTouchesInView = false
            hand.delegate = context.coordinator
            map.addGestureRecognizer(hand)
        }
        map.accessibilityIdentifier = "map.canvas"
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.update(map, with: self)
    }

    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
        map.delegate = nil
        map.removeAnnotations(map.annotations)
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private var parent: JourneyMapCanvas?
        private var shown: [String: MapPinAnnotation] = [:]
        private var lastPins: [MapPin] = []
        private var chosenID: String?
        private var isWinter = false
        private var showsNames = false
        private var route: MKPolyline?
        private var lastMove: UUID?
        private var isMovedByHand = false
        private var isDark = false
        private var wash: MKPolygon?
        private var washColor: UIColor?
        private var personTag: MapPersonTag?
        private var pinCheck: Task<Void, Never>?

        func update(_ map: MKMapView, with new: JourneyMapCanvas) {
            parent = new
            if map.showsUserLocation != new.showsPerson {
                map.showsUserLocation = new.showsPerson
                if !new.showsPerson, let personTag {
                    map.removeAnnotation(personTag)
                    self.personTag = nil
                }
            }
            let margins = UIEdgeInsets(top: 8, left: 14, bottom: max(new.covered.bottom - map.safeAreaInsets.bottom, 0) + 2, right: 14)
            if map.layoutMargins != margins { map.layoutMargins = margins }

            let dark = map.traitCollection.userInterfaceStyle == .dark
            let looksChanged = new.isWinter != isWinter || dark != isDark
            isWinter = new.isWinter
            isDark = dark
            let namesChanged = new.showsNames != showsNames
            showsNames = new.showsNames

            let previous = chosenID
            chosenID = new.chosenID
            if new.pins != lastPins {
                replacePins(on: map, with: new.pins)
                checkPins(on: map)
            }
            if previous != chosenID {
                // A chosen pin leaves its group, and MapKit decides that only when the pin is added.
                let changed = [previous, chosenID].compactMap { $0.flatMap { shown[$0] } }
                map.removeAnnotations(changed)
                map.addAnnotations(changed)
            }
            if looksChanged || namesChanged { redraw(map) }
            if looksChanged || wash == nil { tint(map) }

            if route !== new.route {
                if let route { map.removeOverlay(route) }
                if let next = new.route { map.addOverlay(next, level: .aboveRoads) }
                route = new.route
            }
            if let move = new.move, move.id != lastMove, map.bounds.width > 0 {
                lastMove = move.id
                perform(move, on: map)
                checkPins(on: map)
            }
        }

        /// A tint under the pins: warm paper as in the app's drawings, or cold winter light.
        private func tint(_ map: MKMapView) {
            if let wash { map.removeOverlay(wash) }
            let world = MKMapRect.world
            let corners = [MKMapPoint(x: world.minX, y: world.minY), MKMapPoint(x: world.maxX, y: world.minY),
                           MKMapPoint(x: world.maxX, y: world.maxY), MKMapPoint(x: world.minX, y: world.maxY)]
            switch (isWinter, isDark) {
            case (true, false): washColor = UIColor(red: 0.72, green: 0.87, blue: 0.98, alpha: 0.34)
            case (true, true): washColor = UIColor(red: 0.30, green: 0.48, blue: 0.70, alpha: 0.16)
            case (false, false): washColor = UIColor(red: 1.0, green: 0.93, blue: 0.76, alpha: 0.20)
            case (false, true): washColor = UIColor(white: 0.06, alpha: 0.38)
            }
            let polygon = MKPolygon(points: corners, count: corners.count)
            wash = polygon
            map.insertOverlay(polygon, at: 0, level: .aboveRoads)
        }

        private func replacePins(on map: MKMapView, with pins: [MapPin]) {
            lastPins = pins
            var next: [String: MapPinAnnotation] = [:]
            next.reserveCapacity(pins.count)
            var added: [MapPinAnnotation] = []
            var stale = shown
            for pin in pins {
                if let known = stale.removeValue(forKey: pin.id), known.pin == pin {
                    next[pin.id] = known
                } else {
                    if let replaced = shown[pin.id] { stale[pin.id] = replaced }
                    let annotation = MapPinAnnotation(pin: pin)
                    next[pin.id] = annotation
                    added.append(annotation)
                }
            }
            shown = next
            if !stale.isEmpty { map.removeAnnotations(Array(stale.values)) }
            if !added.isEmpty { map.addAnnotations(added) }
        }

        /// Now and then MapKit does not draw pins that were added while the camera was on its way, or keeps them
        /// grouped as they were from far above. Any touch puts it right, but nobody touches a map that looks
        /// empty, so the pins are added once more.
        private func checkPins(on map: MKMapView) {
            pinCheck?.cancel()
            pinCheck = Task { [weak self, weak map] in
                for pause in [700, 1_500] {
                    try? await Task.sleep(for: .milliseconds(pause))
                    guard !Task.isCancelled, let self, let map, map.window != nil else { return }
                    let area = map.visibleMapRect
                    let inner = area.insetBy(dx: area.width * 0.1, dy: area.height * 0.1)
                    guard self.shown.values.contains(where: { inner.contains(MKMapPoint($0.coordinate)) }), !self.drawsPins(map) || self.keepsOldGroups(map) else { continue }
                    AppLogger.ui("Map: pins were not drawn as they should be, adding them again")
                    let all = Array(self.shown.values)
                    map.removeAnnotations(all)
                    map.addAnnotations(all)
                }
            }
        }

        private func drawsPins(_ map: MKMapView) -> Bool {
            map.annotations.contains { annotation in
                guard annotation is MapPinAnnotation || annotation is MKClusterAnnotation, let view = map.view(for: annotation) else { return false }
                return !view.isHidden && view.alpha > 0 && view.window != nil && map.bounds.intersects(view.convert(view.bounds, to: map))
            }
        }

        /// A ring stands for places that would cover each other; it is out of date once one of them is far from it.
        private func keepsOldGroups(_ map: MKMapView) -> Bool {
            map.annotations.contains { annotation in
                guard let group = annotation as? MKClusterAnnotation, let view = map.view(for: group), !view.isHidden, view.alpha > 0 else { return false }
                let centre = map.convert(group.coordinate, toPointTo: map)
                // MapKit leaves the groups outside the screen as they are.
                guard map.bounds.contains(centre) else { return false }
                return group.memberAnnotations.contains { member in
                    let point = map.convert(member.coordinate, toPointTo: map)
                    return hypot(point.x - centre.x, point.y - centre.y) > 140
                }
            }
        }

        private func redraw(_ map: MKMapView) {
            for annotation in map.annotations {
                switch map.view(for: annotation) {
                case let view as MapPinView: configure(view)
                case let view as MapRingView: view.show(dark: isDark)
                case let view as MapPersonTagView: view.show(dark: isDark)
                default: break
                }
            }
        }

        private func configure(_ view: MapPinView) {
            guard let annotation = view.annotation as? MapPinAnnotation else { return }
            let isChosen = annotation.pin.id == chosenID
            view.show(annotation.pin, chosen: isChosen, snow: isWinter, named: showsNames || (isChosen && annotation.pin.style.kind == .market))
        }

        private func perform(_ move: MapCameraMove, on map: MKMapView) {
            let covered = parent?.covered ?? .zero
            let animated = move.animated && map.window != nil && !UIAccessibility.isReduceMotionEnabled
            // MapKit already keeps clear of the layout margins; only the rest is added here.
            let padding = UIEdgeInsets(top: max(covered.top - map.safeAreaInsets.top, 0) + 44, left: 34, bottom: 24, right: 34 + covered.right)
            let rect: MKMapRect
            switch move.goal {
            case .around(let center, let radius):
                let side = radius * 2 * MKMapPointsPerMeterAtLatitude(center.latitude)
                let point = MKMapPoint(center)
                rect = MKMapRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
            case .fit(let points, let minimumRadius):
                guard let first = points.first else { return }
                var box = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize(width: 1, height: 1))) }
                let least = minimumRadius * 2 * MKMapPointsPerMeterAtLatitude(first.latitude)
                box = box.insetBy(dx: -max(0, (least - box.width) / 2), dy: -max(0, (least - box.height) / 2))
                rect = box
            case .reveal(let coordinate):
                let point = map.convert(coordinate, toPointTo: map)
                // Room below the tip for the name of the place, above the card.
                let free = map.bounds.inset(by: UIEdgeInsets(top: covered.top + 50, left: 26, bottom: covered.bottom + 38, right: 26 + covered.right))
                guard !free.contains(point) else { return }
                isMovedByHand = false
                let shift = CGPoint(x: point.x - free.midX, y: point.y - free.midY)
                let middle = CGPoint(x: map.bounds.midX + shift.x, y: map.bounds.midY + shift.y)
                // `centerCoordinate` sits in the middle of the area inside the margins, so move by the same distance on screen.
                let from = map.convert(CGPoint(x: map.bounds.midX, y: map.bounds.midY), toCoordinateFrom: map)
                let to = map.convert(middle, toCoordinateFrom: map)
                var target = map.centerCoordinate
                target.latitude += to.latitude - from.latitude
                target.longitude += to.longitude - from.longitude
                map.setCenter(target, animated: animated)
                return
            }
            isMovedByHand = false
            map.setVisibleMapRect(rect, edgePadding: padding, animated: animated)
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            switch annotation {
            case is MKUserLocation:
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: MapPersonView.reuseID, for: annotation) as? MapPersonView
                return view
            case is MapPersonTag:
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: MapPersonTagView.reuseID, for: annotation) as? MapPersonTagView
                view?.show(dark: isDark)
                return view
            case is MKClusterAnnotation:
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: MapRingView.reuseID, for: annotation) as? MapRingView
                view?.show(dark: isDark)
                return view
            case let pin as MapPinAnnotation:
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: MapPinView.reuseID, for: annotation) as? MapPinView
                view?.clusteringIdentifier = pin.pin.id == chosenID ? nil : "place"
                if let view { configure(view) }
                return view
            default:
                return nil
            }
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard parent?.showsPerson == true, userLocation.location != nil else { return }
            if let personTag {
                personTag.coordinate = userLocation.coordinate
            } else {
                let tag = MapPersonTag(coordinate: userLocation.coordinate)
                personTag = tag
                mapView.addAnnotation(tag)
            }
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            mapView.deselectAnnotation(annotation, animated: false)
            switch annotation {
            case let pin as MapPinAnnotation:
                parent?.onChoose(pin.pin.id)
            case let group as MKClusterAnnotation:
                open(group, on: mapView)
            default:
                break
            }
        }

        /// Zooms into a group; places in one building cannot be separated, so there a tap goes through them in turn.
        private func open(_ group: MKClusterAnnotation, on map: MKMapView) {
            let members = group.memberAnnotations.compactMap { $0 as? MapPinAnnotation }.sorted { $0.pin.id < $1.pin.id }
            let points = members.map { MKMapPoint($0.coordinate) }
            guard let first = points.first else { return }
            let spread = points.map { $0.distance(to: first) }.max() ?? 0
            if spread < 40 {
                let current = members.firstIndex { $0.pin.id == chosenID }
                parent?.onChoose(members[((current ?? -1) + 1) % members.count].pin.id)
            } else {
                perform(MapCameraMove(goal: .fit(members.map(\.coordinate), minimumRadius: 180)), on: map)
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if overlay === wash {
                let sheet = MKPolygonRenderer(overlay: overlay)
                sheet.fillColor = washColor
                return sheet
            }
            let line = MKPolylineRenderer(overlay: overlay)
            line.strokeColor = isDark ? MapPinArt.lime : MapPinArt.ink
            line.lineWidth = 5
            line.lineCap = .round
            line.lineJoin = .round
            line.lineDashPattern = [0.1, 9]
            return line
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            pinCheck?.cancel()
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            checkPins(on: mapView)
            guard isMovedByHand else { return }
            isMovedByHand = false
            let covered = parent?.covered ?? .zero
            let free = mapView.bounds.inset(by: covered)
            guard free.width > 0, free.height > 0 else { return }
            let start = MKMapPoint(mapView.convert(CGPoint(x: free.minX, y: free.minY), toCoordinateFrom: mapView))
            let end = MKMapPoint(mapView.convert(CGPoint(x: free.maxX, y: free.maxY), toCoordinateFrom: mapView))
            let rect = MKMapRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
            let onSettle = parent?.onSettle
            // The map may call this while SwiftUI is still updating the view.
            DispatchQueue.main.async { onSettle?(rect) }
        }

        // MARK: Tap on empty map

        @objc func handled(_ gesture: UIGestureRecognizer) {
            let isTap = gesture is UITapGestureRecognizer
            if gesture.state == (isTap ? .ended : .began) { isMovedByHand = true }
        }

        @objc func tapped(_ gesture: UITapGestureRecognizer) { parent?.onTapEmpty() }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer is UITapGestureRecognizer else { return true }
            var view = touch.view
            while let current = view {
                if current is MKAnnotationView { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

// MARK: - Annotation views

final class MapPinAnnotation: NSObject, MKAnnotation {
    let pin: MapPin
    var coordinate: CLLocationCoordinate2D { pin.coordinate }
    var title: String? { pin.title }

    init(pin: MapPin) { self.pin = pin }
}

final class MapPinView: MKAnnotationView {
    static let reuseID = "pin"
    private var nameTag: MapNameTag?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        collisionMode = .circle
        canShowCallout = false
    }

    required init?(coder: NSCoder) { nil }

    func show(_ pin: MapPin, chosen: Bool, snow: Bool, named: Bool) {
        let art = MapPinArt.pin(pin.style, chosen: chosen, snow: snow)
        if image !== art {
            image = art
            centerOffset = CGPoint(x: 0, y: -(art.size.height / 2 - MapPinArt.margin))
        }
        displayPriority = .required
        zPriority = chosen ? .max : (pin.isSponsored ? .defaultSelected : .defaultUnselected)
        let words = pin.isSponsored ? "business.sponsored".localized.capitalized(with: AppLanguage.current.locale) : (named ? pin.title : nil)
        if let words {
            let label = nameTag ?? MapNameTag()
            label.show(words, isAd: pin.isSponsored)
            if label.superview == nil { addSubview(label) }
            nameTag = label
            label.center = CGPoint(x: art.size.width / 2, y: art.size.height + label.bounds.height / 2 - 2)
        } else {
            nameTag?.removeFromSuperview()
            nameTag = nil
        }
        isAccessibilityElement = true
        accessibilityTraits = chosen ? [.button, .selected] : .button
        accessibilityLabel = [pin.title, pin.isSponsored ? "business.sponsored.accessibility".localized : nil].compactMap { $0 }.joined(separator: ", ")
        accessibilityIdentifier = "map.pin.\(pin.id)"
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        nameTag?.removeFromSuperview()
        nameTag = nil
    }
}

/// A dark capsule with a name under a pin.
final class MapNameTag: UILabel {
    func show(_ words: String, isAd: Bool) {
        text = words
        font = .systemFont(ofSize: 12, weight: .bold)
        textColor = isAd ? MapPinArt.lime : .white
        backgroundColor = MapPinArt.ink
        textAlignment = .center
        lineBreakMode = .byTruncatingTail
        let width = min(sizeThatFits(CGSize(width: 400, height: 24)).width + 18, 170)
        bounds = CGRect(x: 0, y: 0, width: width, height: 23)
        layer.cornerRadius = 11.5
        layer.masksToBounds = true
        isAccessibilityElement = false
    }
}

final class MapRingView: MKAnnotationView {
    static let reuseID = "ring"

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        collisionMode = .circle
        displayPriority = .required
        canShowCallout = false
    }

    required init?(coder: NSCoder) { nil }

    func show(dark: Bool) {
        guard let group = annotation as? MKClusterAnnotation else { return }
        let pins = group.memberAnnotations.compactMap { ($0 as? MapPinAnnotation)?.pin }
        var slices: [JourneyCategorySwatch] = []
        for pin in pins where !slices.contains(pin.style.swatch) { slices.append(pin.style.swatch) }
        image = MapPinArt.ring(count: pins.count, slices: Array(slices.prefix(5)), dark: dark)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = MapWords.places(pins.count)
        accessibilityIdentifier = "map.group"
    }
}

/// The person: a lime dot in a black ring, nothing like a pin.
final class MapPersonView: MKAnnotationView {
    static let reuseID = "person"

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 92, height: 92)
        isUserInteractionEnabled = false
        canShowCallout = false
        displayPriority = .required
        zPriority = .min
        let halo = CALayer()
        halo.frame = bounds
        halo.cornerRadius = 46
        halo.backgroundColor = UIColor(red: 0.59, green: 0.78, blue: 0, alpha: 0.2).cgColor
        layer.addSublayer(halo)
        for (side, color) in [(CGFloat(30), UIColor.white), (24, MapPinArt.ink), (14, MapPinArt.lime)] {
            let disc = CALayer()
            disc.frame = CGRect(x: 46 - side / 2, y: 46 - side / 2, width: side, height: side)
            disc.cornerRadius = side / 2
            disc.backgroundColor = color.cgColor
            layer.addSublayer(disc)
        }
        isAccessibilityElement = true
        accessibilityLabel = "map.you_are_here".localized
    }

    required init?(coder: NSCoder) { nil }
}

/// The words over the person's dot. The dot lies under the pins so it never hides a place,
/// the words lie over them so the person can always find themselves.
final class MapPersonTag: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D

    init(coordinate: CLLocationCoordinate2D) { self.coordinate = coordinate }
}

final class MapPersonTagView: MKAnnotationView {
    static let reuseID = "person-tag"
    private let words = MapNameTag()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        canShowCallout = false
        displayPriority = .required
        zPriority = .max
        addSubview(words)
    }

    required init?(coder: NSCoder) { nil }

    func show(dark: Bool) {
        words.show("map.you_are_here".localized, isAd: false)
        words.textColor = dark ? MapPinArt.ink : MapPinArt.lime
        words.backgroundColor = dark ? MapPinArt.lime : MapPinArt.ink
        frame.size = words.bounds.size
        words.frame.origin = .zero
        centerOffset = CGPoint(x: 0, y: -36)
    }
}

/// Counted words: "1 місце", "3 місця", "7 місць".
enum MapWords {
    static func places(_ count: Int, language: AppLanguage = .current) -> String {
        let tens = count % 100, ones = count % 10
        let form: String
        if count == 1 {
            form = "one"
        } else if language == .uk {
            form = ones == 1 && tens != 11 ? "one" : ((2...4).contains(ones) && !(12...14).contains(tens) ? "few" : "many")
        } else {
            form = "many"
        }
        return "map.places.\(form)".localized(with: count)
    }

    static func distance(_ metres: CLLocationDistance) -> String {
        if metres < 1_000 { return "map.distance_m".localized(with: max(10, Int((metres / 10).rounded()) * 10)) }
        let kilometres = metres / 1_000
        let number = kilometres.formatted(.number.precision(.fractionLength(0...(kilometres < 10 ? 1 : 0))).locale(AppLanguage.current.locale))
        return "map.distance_km".localized(with: number)
    }
}
