//
//  TemplatesView.swift
//  sweezy
//
//  Created by Vladyslav Katash on 14.10.2025.
//

import Combine
import SwiftUI

struct TemplatesView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var accountManager: AccountManager
    @Environment(\.dismiss) private var dismiss
    private let initialTemplateIDs: Set<String>
    @State private var selectedCategory: TemplateCategory?
    @State private var searchText: String = ""
    @State private var contentRevision = 0

    init(initialTemplateIDs: [String] = []) {
        self.initialTemplateIDs = Set(initialTemplateIDs.map { $0.lowercased() })
    }

    private var baseTemplates: [DocumentTemplate] {
        let localeTemplates = appContainer.contentService.getTemplatesForLocale(appContainer.currentLocale.identifier)
        guard !initialTemplateIDs.isEmpty else {
            return localeTemplates
        }

        let explicitMatches = appContainer.contentService.templates.filter {
            initialTemplateIDs.contains($0.id.uuidString.lowercased())
        }

        return explicitMatches.isEmpty ? localeTemplates : explicitMatches
    }
    
    private var filteredTemplates: [DocumentTemplate] {
        let templates = baseTemplates
        
        let byCategory = selectedCategory == nil ? templates : templates.filter { $0.category == selectedCategory }
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let bySearch = trimmed.isEmpty ? byCategory : byCategory.filter { $0.title.localizedCaseInsensitiveContains(trimmed) || $0.description.localizedCaseInsensitiveContains(trimmed) }
        return bySearch.sorted { $0.title < $1.title }
    }
    
    var body: some View {
        ZStack {
                JourneyPageBackground()
                
                VStack(spacing: 0) {
                    headerSection

                    searchSection
                    categoryFiltersSection
                
                    contentSection
                }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: { dismiss() }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(JourneyVisual.secondaryText)
                }
            }
        }
        .task {
            if appContainer.contentService.templates.isEmpty {
                await appContainer.contentService.refreshContent()
            }
        }
        // The letters can arrive while this page is open.
        .onReceive(catalogChanges) { _ in contentRevision &+= 1 }
        .featureOnboarding(.templates)
    }

    private var catalogChanges: AnyPublisher<Void, Never> {
        guard let service = appContainer.contentService as? ContentService else {
            return Empty().eraseToAnyPublisher()
        }
        // dropFirst: @Published replays its current value on subscribe.
        return service.$templates.dropFirst().map { _ in () }
            .merge(with: service.$isLoading.removeDuplicates().dropFirst().map { _ in () })
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }
    
    // MARK: - Header Section
    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            EditorialKicker(text: "home.section.tools".localized)
            Text("home.tool.letters".localized)
                .font(Editorial.display(30))
                .foregroundColor(JourneyVisual.primaryText)
            HStack(spacing: 8) {
                Text(country.flag)
                Text("templates.subtitle".localized)
                    .font(.system(size: 14))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Editorial.pagePadding)
        .padding(.top, 8)
        .accessibilityIdentifier("templates.header")
    }

    private var country: ResidenceCountry {
        appContainer.userProfile?.country
            ?? ResidenceCountry(rawValue: APIClient.countryCode)
            ?? .switzerland
    }

    /// Only categories that actually have letters for this country and language.
    private var availableCategories: [TemplateCategory] {
        let present = Set(baseTemplates.map(\.category))
        return TemplateCategory.allCases.filter { present.contains($0) }
    }

    // MARK: - Search Section
    private var searchSection: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(Theme.Colors.textSecondary)
                
                TextField("Пошук шаблонів...".localized, text: $searchText)
                    .foregroundColor(Theme.Colors.textPrimary)
                
                if !searchText.isEmpty {
                    Button(action: { searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(Theme.Colors.textTertiary)
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Theme.Colors.tertiaryBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.clear, lineWidth: 1)
            )
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
    }
    
    // MARK: - Category Filters
    private var categoryFiltersSection: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                TemplateCategoryChip(
                    title: "common.all".localized,
                    isSelected: selectedCategory == nil,
                    icon: "doc.on.doc"
                ) {
                    selectedCategory = nil
                }
                
                ForEach(availableCategories, id: \.self) { category in
                    TemplateCategoryChip(
                        title: category.localizedName,
                        isSelected: selectedCategory == category,
                        icon: category.iconName
                    ) {
                        selectedCategory = selectedCategory == category ? nil : category
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
        .padding(.vertical, Theme.Spacing.sm)
    }
    
    // MARK: - Content Section
    private var contentSection: some View {
        let _ = contentRevision
        return Group {
            if appContainer.contentService.isLoading, appContainer.contentService.templates.isEmpty {
                loadingView
            } else if filteredTemplates.isEmpty {
                emptyStateView
            } else {
                // Public (non-account-based) content must be accessible without login (App Store 5.1.1).
                templatesListSection
            }
        }
    }
    
    private var loadingView: some View {
        VStack(spacing: Theme.Spacing.md) {
            ForEach(0..<3, id: \.self) { idx in
                TemplateShimmerView()
                    .padding(.horizontal, Theme.Spacing.md)
            }
            Spacer()
        }
        .padding(.top, Theme.Spacing.md)
    }
    
    private var emptyStateView: some View {
        VStack(spacing: Theme.Spacing.lg) {
            Image(systemName: "doc.text")
                .font(.system(size: 60))
                .foregroundColor(Theme.Colors.textTertiary)
            
            VStack(spacing: Theme.Spacing.sm) {
                Text("Шаблони не знайдено".localized)
                    .font(Theme.Typography.headline)
                    .foregroundColor(Theme.Colors.textPrimary)
                
                Text("Спробуйте змінити фільтри".localized)
                    .font(Theme.Typography.subheadline)
                    .foregroundColor(Theme.Colors.textSecondary)
            }
            
            Button(action: { selectedCategory = nil; searchText = "" }) {
                Text("Скинути фільтри".localized)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(JourneyVisual.accentText)
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private var lockOverlay: some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: "lock.fill")
                .font(.system(size: 40))
                .foregroundColor(JourneyVisual.accentStrong)
            
            Text("Зареєструйтесь для доступу".localized)
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary)
            
            Text("Шаблони доступні для зареєстрованих користувачів".localized)
                .font(.subheadline)
                .foregroundColor(Theme.Colors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(Theme.Spacing.xl)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Theme.Colors.card)
        )
        .padding(Theme.Spacing.xl)
    }
    
    private func rowSubtitle(_ template: DocumentTemplate) -> String {
        let trimmed = template.description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return template.category.localizedName }
        let firstSentence = trimmed.split(separator: ".", maxSplits: 1).first.map(String.init) ?? trimmed
        return firstSentence
    }

    private var templatesListSection: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(filteredTemplates) { template in
                    NavigationLink(destination: TemplateDetailView(template: template)) {
                        EditorialRow(
                            icon: template.category.iconName,
                            title: template.title,
                            subtitle: rowSubtitle(template),
                            badge: template.placeholders.isEmpty ? nil : "PDF"
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.vertical, Theme.Spacing.sm)
            .padding(.bottom, 100)
        }
    }
}

// MARK: - Category Chip
struct TemplateCategoryChip: View {
    let title: String
    let isSelected: Bool
    let icon: String
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption)
                Text(title)
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                Group {
                    if isSelected {
                        Theme.Colors.accent
                    } else {
                        Theme.Colors.tertiaryBackground
                    }
                }
            )
            .foregroundColor(
                isSelected
                    ? .black
                    : Theme.Colors.textPrimary
            )
            .cornerRadius(20)
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .stroke(
                        isSelected
                            ? Color.clear
                            : Color.clear,
                        lineWidth: 1
                    )
            )
        }
    }
}

// MARK: - Template Card View
struct TemplateCardView: View {
    let template: DocumentTemplate
    
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(template.category.swiftUIColor.opacity(0.15))
                        .frame(width: 50, height: 50)
                    
                    Image(systemName: template.category.iconName)
                        .font(.title3)
                        .foregroundColor(template.category.swiftUIColor)
                }
                
                VStack(alignment: .leading, spacing: 4) {
                        Text(template.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Theme.Colors.textPrimary)
                            .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        
                        Text(template.description)
                        .font(.caption)
                        .foregroundColor(Theme.Colors.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    }
                    
                    Spacer()
                    
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(Theme.Colors.textTertiary)
            }
            
            // Tags row
            HStack(spacing: 8) {
                TagPill(text: template.category.localizedName, color: template.category.swiftUIColor)
                TagPill(text: template.templateType.localizedName, color: .purple)
                    
                    Spacer()
                    
                    if template.isOfficial {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption2)
                        Text("Офіційний".localized)
                            .font(.caption2.weight(.medium))
                        }
                        .foregroundColor(.green)
                    }
                }
            }
        .padding(Theme.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Theme.Colors.adaptiveCard)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Theme.Colors.adaptiveBorder.opacity(0.45), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.05), radius: 8, x: 0, y: 4)
        )
    }
}

// MARK: - Tag Pill
struct TagPill: View {
    let text: String
    let color: Color
    
    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                color.opacity(0.15)
            )
            .foregroundColor(color)
            .cornerRadius(6)
    }
}

// MARK: - Template Detail View (Redesigned)
struct TemplateDetailView: View {
    let template: DocumentTemplate
    /// Values another screen already knows (dates, the person's name), by placeholder id.
    var initialValues: [String: String] = [:]
    @EnvironmentObject private var appContainer: AppContainer
    @State private var fieldValues: [String: String] = [:]
    @State private var showingPreview = false
    @State private var isGenerating = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                templateHeader
                formSection
                    .padding(.top, 26)
                generateButton
                    .padding(.top, 24)
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 128)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(JourneyPageBackground(isCalm: true))
        .navigationBarTitleDisplayMode(.inline)
        .interactiveSwipeBackEnabled()
        .accessibilityIdentifier("templates.detail")
        .sheet(isPresented: $showingPreview) {
            DocumentPreviewView(
                baseTemplate: template,
                templatesGroup: groupTemplates,
                fieldValues: fieldValues
            )
        }
        .onAppear {
            initializeFieldValues()
        }
    }

    // MARK: - Header
    private var templateHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            EditorialKicker(text: "\(template.category.localizedName) · \(template.templateType.localizedName)")
            Text(template.title)
                .font(Editorial.display(28))
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            if !template.description.isEmpty {
                Text(template.description)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            if template.isOfficial {
                Label("Офіційний".localized, systemImage: "checkmark.seal.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(JourneyVisual.accentText)
                    .padding(.top, 4)
            }
        }
    }

    // MARK: - Form Section
    private var formSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            EditorialSectionHeader(title: "Заповніть форму".localized)
            ForEach(template.placeholders.sorted { $0.order < $1.order }) { placeholder in
                TemplateFieldView(
                    placeholder: placeholder,
                    value: Binding(
                        get: { fieldValues[placeholder.id] ?? "" },
                        set: { fieldValues[placeholder.id] = $0 }
                    )
                )
            }
        }
    }

    // MARK: - Generate Button
    private var generateButton: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: {
                isGenerating = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    generateDocument()
                    isGenerating = false
                }
            }) {
                HStack(spacing: 8) {
                    if isGenerating {
                        ProgressView().tint(Theme.Colors.card)
                    } else {
                        Text("Створити документ".localized)
                        Image(systemName: "arrow.right")
                    }
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(allRequiredFieldsFilled ? Theme.Colors.card : JourneyVisual.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(allRequiredFieldsFilled ? JourneyVisual.primaryText : JourneyVisual.softSurface, in: Capsule())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
            .disabled(!allRequiredFieldsFilled || isGenerating)
            .accessibilityIdentifier("templates.generate")

            if !allRequiredFieldsFilled {
                Text("* " + "Обов'язкове поле".localized)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
        }
    }

    private var allRequiredFieldsFilled: Bool {
        template.hasAllRequiredFields(values: fieldValues)
    }
    
    private func initializeFieldValues() {
        for placeholder in template.placeholders {
            if fieldValues[placeholder.id] == nil {
                fieldValues[placeholder.id] = initialValues[placeholder.id] ?? placeholder.defaultValue ?? ""
            }
        }
    }
    
    private func generateDocument() {
        showingPreview = true
    }
    
    // MARK: - Template group helpers
    private var groupTemplates: [DocumentTemplate] {
        guard let groupTag = template.tags.first(where: { $0.hasPrefix("group:") }) else {
            return [template]
        }
        let all = appContainer.contentService.templates.filter { $0.tags.contains(groupTag) }
        if all.isEmpty {
            return [template]
        }
        return all
    }
}

// MARK: - Template Field View
struct TemplateFieldView: View {
    let placeholder: TemplatePlaceholder
    @Binding var value: String
    
    private static let iso8601Formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter
    }()
    
    private static let displayDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.current.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Text(placeholder.label)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                if placeholder.isRequired {
                    Text("*")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(JourneyVisual.secondaryText)
                }
            }
            if let description = placeholder.description, !description.isEmpty {
                Text(description)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            fieldInput
        }
    }

    /// German nouns keep their capital letter in the prompt.
    private var labelPrompt: String {
        let label = AppLanguage.current == .de ? placeholder.label : placeholder.label.lowercased()
        return "Введіть %@".localized(with: label)
    }

    @ViewBuilder
    private var fieldInput: some View {
                switch placeholder.type {
                case .text:
            styledTextField(placeholder: labelPrompt)
                
                case .multilineText:
            styledTextField(placeholder: labelPrompt, isMultiline: true)
                
                case .email:
            styledTextField(placeholder: "Введіть email".localized, keyboardType: .emailAddress)
                
                case .phone:
            styledTextField(placeholder: "Введіть номер телефону".localized, keyboardType: .phonePad)
                
                case .number:
            styledTextField(placeholder: "Введіть число".localized, keyboardType: .numberPad)
                
                case .date:
            styledDatePicker
                
                case .dropdown:
                    if let options = placeholder.options {
                styledDropdown(options: options)
                    }
                
                case .checkbox:
            styledToggle
                
                default:
            styledTextField(placeholder: labelPrompt)
        }
    }
    
    private func styledTextField(placeholder placeholderText: String, keyboardType: UIKeyboardType = .default, isMultiline: Bool = false) -> some View {
        Group {
            if isMultiline {
                TextField(placeholderText, text: $value, axis: .vertical)
                    .lineLimit(3...6)
            } else {
                TextField(placeholderText, text: $value)
            }
        }
        .keyboardType(keyboardType)
        .autocapitalization(keyboardType == .emailAddress ? .none : .sentences)
        .font(.system(size: 16, weight: .medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
        .foregroundColor(JourneyVisual.primaryText)
    }
    
    private var styledDatePicker: some View {
        DatePicker("", selection: Binding(
            get: { Self.iso8601Formatter.date(from: value) ?? Date() },
            set: { value = Self.iso8601Formatter.string(from: $0) }
        ), displayedComponents: .date)
        .datePickerStyle(.compact)
        .labelsHidden()
        .tint(JourneyVisual.primaryText)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
    }
    
    private func styledDropdown(options: [String]) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button(option) {
                    value = option
                }
            }
        } label: {
            HStack {
                Text(value.isEmpty ? "Оберіть...".localized : value)
                    .foregroundColor(value.isEmpty
                        ? Theme.Colors.textTertiary
                        : Theme.Colors.textPrimary)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.caption)
                    .foregroundColor(Theme.Colors.textSecondary)
            }
            .font(.system(size: 16, weight: .medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
        }
    }
    
    private var styledToggle: some View {
        Toggle(isOn: Binding(
            get: { value == "true" },
            set: { value = $0 ? "true" : "false" }
        )) {
            EmptyView()
        }
        .toggleStyle(SwitchToggleStyle(tint: JourneyVisual.primaryText))
    }
}

// MARK: - Document Preview View (Redesigned)
struct DocumentPreviewView: View {
    let baseTemplate: DocumentTemplate
    let templatesGroup: [DocumentTemplate]
    let fieldValues: [String: String]
    @Environment(\.dismiss) private var dismiss
    @State private var isExporting = false
    @State private var selectedLanguage: String
    
    init(baseTemplate: DocumentTemplate, templatesGroup: [DocumentTemplate], fieldValues: [String: String]) {
        self.baseTemplate = baseTemplate
        self.templatesGroup = templatesGroup
        self.fieldValues = fieldValues
        _selectedLanguage = State(initialValue: baseTemplate.language)
    }
    
    var body: some View {
        NavigationStack {
            ZStack {
                JourneyPhotoBackground(imageName: JourneyBackdrop.city.rawValue, blurRadius: 8, darkness: 0.76)
                
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                        if availableLanguages.count > 1 {
                            HStack(spacing: 8) {
                                Text("Мова листа".localized)
                                    .font(.caption)
                                    .foregroundColor(Theme.Colors.textSecondary)
                                
                                Spacer()
                                
                                Picker("", selection: $selectedLanguage) {
                                    ForEach(availableLanguages, id: \.self) { code in
                                        Text(languageDisplayName(for: code))
                                            .tag(code)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .frame(maxWidth: 240)
                            }
                            .padding(.horizontal, Theme.Spacing.md)
                        }
                        
                        Text(generatedContent)
                            .font(.system(.body, design: .monospaced))
                            .foregroundColor(Theme.Colors.textPrimary)
                            .padding(Theme.Spacing.lg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Theme.Colors.adaptiveCard)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Theme.Colors.adaptiveBorder.opacity(0.45), lineWidth: 1)
                            )
                        
                        Spacer(minLength: 100)
                    }
                        .padding(Theme.Spacing.md)
                }
            }
            .navigationTitle("Попередній перегляд".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.Colors.textSecondary)
                    }
                }
                
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button(action: copyToClipboard) {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc")
                            Text("Копіювати".localized)
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(JourneyVisual.accentText)
                    }
                    
                    Button(action: shareDocument) {
                        HStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.up")
                            Text("Експорт".localized)
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(JourneyVisual.accentText)
                    }
                }
            }
        }
        .journeyScreen(.city, darkness: 0.76)
    }
    
    // MARK: - Derived content
    private var availableLanguages: [String] {
        let codes = Set(templatesGroup.map { $0.language })
        return Array(codes).sorted()
    }
    
    private var currentTemplate: DocumentTemplate {
        if let match = templatesGroup.first(where: { $0.language.lowercased() == selectedLanguage.lowercased() }) {
            return match
        }
        return baseTemplate
    }
    
    private var generatedContent: String {
        currentTemplate.generateContent(with: fieldValues)
    }
    
    private func languageDisplayName(for code: String) -> String {
        switch code.lowercased() {
        case "uk": return "Українська".localized
        case "de": return "Deutsch"
        case "en": return "English"
        default: return code.uppercased()
        }
    }
    
    // MARK: - Actions
    private func copyToClipboard() {
        UIPasteboard.general.string = generatedContent
    }
    
    private func shareDocument() {
        // This preview is itself a sheet, so the share sheet must go on top of it,
        // not on the root controller that is already presenting.
        if let pdfURL = createPDF(from: generatedContent, title: currentTemplate.title) {
            presentShare([pdfURL])
        } else {
            presentShare([generatedContent])
        }
    }
    
    private func createPDF(from text: String, title: String) -> URL? {
        do {
            let safeTitle = title.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
            return try PaginatedTextPDFExporter().export(
                text: text,
                filename: "\(safeTitle).pdf",
                title: title
            )
        } catch {
            AppLogger.error("Failed to create PDF: \(error)")
            return nil
        }
    }
}

// MARK: - Template Shimmer View
struct TemplateShimmerView: View {
    @State private var animate = false
    
    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            Circle()
                .fill(Color.gray.opacity(0.2))
                .frame(width: 50, height: 50)
            
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.gray.opacity(0.2))
                    .frame(height: 16)
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.gray.opacity(0.2))
                    .frame(width: 160, height: 14)
            }
            Spacer()
        }
        .padding(Theme.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.gray.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.gray.opacity(0.1), lineWidth: 1)
        )
        .overlay(
            LinearGradient(
                colors: [
                    Color.white.opacity(0),
                    Color.white.opacity(0.3),
                    Color.white.opacity(0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
                .rotationEffect(.degrees(30))
                .offset(x: animate ? 400 : -400)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .onAppear {
            withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
                animate = true
            }
        }
    }
}

// MARK: - Template Shimmer Row (Legacy support)
struct TemplateShimmerRow: View {
    var body: some View {
        TemplateShimmerView()
    }
}

// MARK: - Template Card (Legacy support)
struct TemplateCard: View {
    let template: DocumentTemplate
    
    var body: some View {
        TemplateCardView(template: template)
    }
}

#Preview {
    TemplatesView()
        .environmentObject(AppContainer())
        .environmentObject(AppLockManager())
        .environmentObject(AccountManager())
}
