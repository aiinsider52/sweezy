//
//  OfflineMapCacheService.swift
//  sweezy
//

import Foundation
import MapKit
import SwiftUI
import UIKit

/// Pictures of the map around a place of discovery, kept on request. They stay in the caches folder: Apple allows
/// its maps to be stored for a while only, so the system may clear them, and `hasSnapshot` always asks the disk.
@MainActor
final class OfflineMapCacheService: ObservableObject {
    private let folderName = "OfflineMap"
    private var folderURL: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(folderName, isDirectory: true)
    }
    private func snapshotURL(for id: String) -> URL {
        let safe = id.replacingOccurrences(of: "/", with: "-")
        return folderURL.appendingPathComponent("\(safe).png")
    }
    
    init() {
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
    }
    
    func hasSnapshot(for id: String) -> Bool {
        FileManager.default.fileExists(atPath: snapshotURL(for: id).path)
    }

    func loadSnapshot(for id: String) -> UIImage? {
        guard let data = try? Data(contentsOf: snapshotURL(for: id)) else { return nil }
        return UIImage(data: data)
    }
    
    func saveSnapshot(for id: String, center: CLLocationCoordinate2D, span: MKCoordinateSpan) async throws {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: center, span: span)
        options.size = CGSize(width: 1200, height: 900)
        options.scale = min(UIScreen.main.scale, 2)
        let snapshot = try await MKMapSnapshotter(options: options).start()
        guard let data = Self.marked(snapshot, at: center).pngData() else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try data.write(to: snapshotURL(for: id), options: .atomic)
        objectWillChange.send()
    }

    func removeSnapshot(for id: String) {
        try? FileManager.default.removeItem(at: snapshotURL(for: id))
        objectWillChange.send()
    }

    /// The snapshot is a bare map; without a pin nobody can tell which place it was saved for.
    private static func marked(_ snapshot: MKMapSnapshotter.Snapshot, at center: CLLocationCoordinate2D) -> UIImage {
        let image = snapshot.image
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(at: .zero)
            let symbol = UIImage(systemName: "mappin.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 56, weight: .bold)
                .applying(UIImage.SymbolConfiguration(paletteColors: [.black, UIColor(JourneyVisual.lime)])))
            guard let symbol else { return }
            let point = snapshot.point(for: center)
            symbol.draw(at: CGPoint(x: point.x - symbol.size.width / 2, y: point.y - symbol.size.height / 2))
        }
    }
}

