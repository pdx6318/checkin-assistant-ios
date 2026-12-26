import SwiftUI
import UIKit

enum Theme {
    static let accent = Color(red: 0.10, green: 0.60, blue: 0.65)
    static let accentDeep = Color(red: 0.15, green: 0.40, blue: 0.78)
    static let success = Color(red: 0.10, green: 0.62, blue: 0.40)
    static let warning = Color(red: 0.93, green: 0.58, blue: 0.10)
    static let danger = Color(red: 0.87, green: 0.27, blue: 0.24)
    static let gradient = LinearGradient(
        colors: [Color(red: 0.10, green: 0.57, blue: 0.64), Color(red: 0.16, green: 0.39, blue: 0.78)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    static let card = Color(UIColor.secondarySystemGroupedBackground)
    static let page = Color(UIColor.systemGroupedBackground)
    static let fill = Color(UIColor.tertiarySystemFill)
}

extension RunStatus {
    var color: Color {
        switch self {
        case .success, .alreadyDone: return Theme.success
        case .partial, .missingCredential: return Theme.warning
        case .failed, .expired: return Theme.danger
        }
    }

    var symbol: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .alreadyDone: return "checkmark.seal.fill"
        case .partial: return "exclamationmark.triangle.fill"
        case .failed: return "xmark.circle.fill"
        case .expired: return "key.fill"
        case .missingCredential: return "lock.fill"
        }
    }
}

extension StepOutcome {
    var color: Color {
        switch self {
        case .success, .alreadyDone: return Theme.success
        case .failed: return Theme.danger
        case .expired: return Theme.warning
        }
    }

    var symbol: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .alreadyDone: return "checkmark.seal.fill"
        case .failed: return "xmark.circle.fill"
        case .expired: return "key.fill"
        }
    }
}

/// 统一风格的卡片容器
struct SectionCard<Content: View>: View {
    let title: String
    let icon: String
    let content: Content

    init(title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 20)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }
            content
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension View {
    func cardStyle(cornerRadius: CGFloat = 16, padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
