import SwiftUI

// MARK: - Shared Password Strength Model
struct PasswordStrength {
    let password: String
    var hasMinLength: Bool { password.count >= 8 }
    var hasUpper: Bool { password.range(of: "[A-Z]", options: .regularExpression) != nil }
    var hasLower: Bool { password.range(of: "[a-z]", options: .regularExpression) != nil }
    var hasDigit: Bool { password.range(of: "[0-9]", options: .regularExpression) != nil }
    var hasSpecial: Bool { password.rangeOfCharacter(from: CharacterSet.punctuationCharacters.union(.symbols)) != nil }
    var noSpaces: Bool { password.range(of: "\\s", options: .regularExpression) == nil }
    var isStrong: Bool { hasMinLength && hasUpper && hasLower && hasDigit && hasSpecial && noSpaces }
}

// MARK: - Shared Password Checklist View
struct PasswordChecklist: View {
    let password: String
    private var strength: PasswordStrength { PasswordStrength(password: password) }
    
    private struct ChecklistRule: Identifiable {
        let id: String
        let text: String
        let isOk: Bool
    }
    
    private var rules: [ChecklistRule] {
        [
            ChecklistRule(id: "length", text: "Не менше 8 символів".localized, isOk: strength.hasMinLength),
            ChecklistRule(id: "upper", text: "Щонайменше 1 велика літера".localized, isOk: strength.hasUpper),
            ChecklistRule(id: "lower", text: "Щонайменше 1 мала літера".localized, isOk: strength.hasLower),
            ChecklistRule(id: "digit", text: "Щонайменше 1 цифра".localized, isOk: strength.hasDigit),
            ChecklistRule(id: "special", text: "Щонайменше 1 спецсимвол".localized, isOk: strength.hasSpecial),
            ChecklistRule(id: "spaces", text: "Без пробілів".localized, isOk: strength.noSpaces)
        ]
    }
    
    var body: some View {
        Group {
            // Підказки з'являються тільки після того, як користувач почав вводити пароль
            if password.isEmpty {
                EmptyView()
            } else {
                // Невиконані правила зверху, виконані плавно «переїжджають» вниз
                let ordered = rules.sorted { lhs, rhs in
                    if lhs.isOk == rhs.isOk {
                        return lhs.id < rhs.id
                    }
                    return !lhs.isOk && rhs.isOk
                }
                
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(ordered) { rule in
                        row(for: rule)
                    }
                }
                .padding(.top, 2)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        // Плавна анімація появи та перестановки пунктів при зміні паролю
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: password)
    }
    
    @ViewBuilder
    private func row(for rule: ChecklistRule) -> some View {
        HStack(spacing: 6) {
            Image(systemName: rule.isOk ? "checkmark.circle.fill" : "circle")
                .foregroundColor(rule.isOk ? JourneyVisual.accentStrong : JourneyVisual.secondaryText.opacity(0.6))
                .font(.system(size: 13, weight: .semibold))
            Text(rule.text)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(rule.isOk ? JourneyVisual.secondaryText : JourneyVisual.primaryText)
        }
    }
}


