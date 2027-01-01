//
//  WhatsNewView.swift
//  sweezy
//
//  Created by AI Assistant on 16.10.2025.
//

import SwiftUI

struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lastSeenVersion") private var lastSeenVersion = ""

    private let currentVersion = Bundle.main.appVersion
    private let features = WhatsNewFeature.currentVersionFeatures

    var body: some View {
        ZStack {
            JourneyPageBackground()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 30) {
                    header
                    VStack(alignment: .leading, spacing: 26) {
                        ForEach(features) { WhatsNewFeatureRow(feature: $0) }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 52)
                .padding(.bottom, 24)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(width: 44, height: 44)
                    .background(Theme.Colors.card, in: Circle())
                    .overlay(Circle().stroke(JourneyVisual.softBorder))
            }
            .accessibilityLabel("common.close".localized)
            .padding(.trailing, 16)
            .padding(.top, 14)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            AuthPrimaryButton(title: "common.continue".localized, identifier: "whatsnew.continue", action: close)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background(JourneyVisual.pageBackground.opacity(0.96).ignoresSafeArea(edges: .bottom))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("whats_new.title".localized)
                    .font(.system(size: 40, weight: .black))
                    .tracking(-1.4)
                    .foregroundColor(JourneyVisual.primaryText)
                Text("whats_new.version".localized(with: currentVersion))
                    .font(.system(size: 40, weight: .black))
                    .tracking(-1.4)
                    .foregroundColor(JourneyVisual.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 2)
                    .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.leading, -6)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text("whats_new.subtitle".localized)
                .font(.system(size: 17))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func close() {
        lastSeenVersion = currentVersion
        dismiss()
    }
}

// MARK: - Feature Row

struct WhatsNewFeatureRow: View {
    let feature: WhatsNewFeature

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            JourneyCategoryIcon(symbol: feature.icon, swatch: feature.swatch, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(feature.title)
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundColor(JourneyVisual.primaryText)
                Text(feature.description)
                    .font(.system(size: 15))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Feature Model

struct WhatsNewFeature: Identifiable {
    let id: Int
    let icon: String
    let swatch: JourneyCategorySwatch
    var title: String { "whats_new.feature\(id).title".localized }
    var description: String { "whats_new.feature\(id).description".localized }

    // Current release highlights
    static let currentVersionFeatures = [
        WhatsNewFeature(id: 1, icon: "wifi.slash", swatch: JourneyCategoryPalette.lime),
        WhatsNewFeature(id: 2, icon: "calendar.badge.clock", swatch: JourneyCategoryPalette.sky),
        WhatsNewFeature(id: 3, icon: "person.text.rectangle.fill", swatch: JourneyCategoryPalette.sand),
        WhatsNewFeature(id: 4, icon: "briefcase.fill", swatch: JourneyCategoryPalette.coral),
        WhatsNewFeature(id: 5, icon: "bolt.fill", swatch: JourneyCategoryPalette.teal)
    ]
}
