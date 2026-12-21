import SwiftUI
import UIKit

/// The home-screen icons people can pick: the lime S with a snow cap (the primary icon), the alpine cabin
/// Sweezy used before, and the cabin in snow.
/// The alternate ones are app icon sets in the asset catalog (built with "include all app icon assets").
struct AppIconOption: Identifiable, Equatable {
    let id: String
    /// Name for `setAlternateIconName`; nil is the primary icon.
    let alternateName: String?
    let previewAsset: String

    var title: String { "appicon.option.\(id)".localized }
    var subtitle: String { "appicon.option.\(id).text".localized }

    static let lime = AppIconOption(id: "lime", alternateName: nil, previewAsset: "AppIconPreviewLime")
    static let classic = AppIconOption(id: "classic", alternateName: "AppIconCabin", previewAsset: "AppIconPreviewClassic")
    static let winter = AppIconOption(id: "winter", alternateName: "AppIconWinter", previewAsset: "AppIconPreviewWinter")
    static let all: [AppIconOption] = [.lime, .classic, .winter]

    static func option(alternateName: String?) -> AppIconOption {
        all.first { $0.alternateName == alternateName } ?? .lime
    }

    @MainActor static var current: AppIconOption {
        option(alternateName: UIApplication.shared.alternateIconName)
    }
}

struct AppIconPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selected = AppIconOption.current
    @State private var isChanging = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    preview
                    VStack(spacing: 0) {
                        ForEach(AppIconOption.all) { option in
                            optionRow(option)
                        }
                    }
                    .padding(.top, 18)

                    Text("appicon.note".localized)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 18)
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .background(JourneyVisual.pageBackground.ignoresSafeArea())
            .navigationTitle("appicon.title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done".localized) { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .alert("errors.title".localized, isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("common.ok".localized) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .accessibilityIdentifier("appicon.picker")
    }

    private var preview: some View {
        VStack(spacing: 10) {
            iconImage(selected, size: 120)
                .id(selected.id)
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            Text("Sweezy")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 230)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: selected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(selected.title)
    }

    private func optionRow(_ option: AppIconOption) -> some View {
        let isOn = option == selected
        return Button {
            choose(option)
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    iconImage(option, size: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(option.title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                        Text(option.subtitle)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    ZStack {
                        Circle()
                            .strokeBorder(isOn ? JourneyVisual.primaryText : JourneyVisual.softBorder, lineWidth: isOn ? 7 : 2)
                        if isOn {
                            Circle().fill(JourneyVisual.lime).frame(width: 10, height: 10)
                        }
                    }
                    .frame(width: 24, height: 24)
                }
                .padding(.vertical, 14)
                Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isChanging)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("appicon.option.\(option.id)")
    }

    private func iconImage(_ option: AppIconOption, size: CGFloat) -> some View {
        Image(option.previewAsset)
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
            .accessibilityHidden(true)
    }

    private func choose(_ option: AppIconOption) {
        guard option != selected, !isChanging else { return }
        guard UIApplication.shared.supportsAlternateIcons else {
            errorMessage = "appicon.error".localized
            return
        }
        let previous = selected
        selected = option
        isChanging = true
        Task { @MainActor in
            do {
                try await UIApplication.shared.setAlternateIconName(option.alternateName)
            } catch {
                // iOS rate-limits its "icon changed" alert and then reports EAGAIN even though the icon did change,
                // so trust the icon the system now reports.
                if UIApplication.shared.alternateIconName != option.alternateName {
                    #if DEBUG
                    NSLog("[AppIcon] setAlternateIconName(%@) failed: %@", option.alternateName ?? "nil", String(describing: error))
                    #endif
                    selected = previous
                    errorMessage = "appicon.error".localized
                }
            }
            isChanging = false
        }
    }
}
