// Colors from the approved mockups (docs/design/ios/ios.css, part 2): the desktop's warm
// paper and ink, mapped to iOS roles, light and dark. One tint: ink.

import SwiftUI
import UIKit

public enum Theme {
    private static func c(_ light: UInt32, _ dark: UInt32, _ la: CGFloat = 1, _ da: CGFloat = 1) -> Color {
        Color(UIColor { t in
            t.userInterfaceStyle == .dark ? UIColor(hex: dark, alpha: da) : UIColor(hex: light, alpha: la)
        })
    }

    public static let bg = c(0xF7F6F4, 0x121110)
    public static let cell = c(0xFFFFFF, 0x1F1E1C)
    public static let label = c(0x1D1C1A, 0xF2F0ED)
    public static let label2 = c(0x5E5B56, 0xB3AEA7)
    public static let label3 = c(0x6E6A64, 0x9A958E)
    public static let separator = c(0x3C3732, 0xEBE4DC, 0.16, 0.14)
    public static let fill = c(0x787068, 0xEBE4DC, 0.14, 0.10)
    public static let tint = c(0x1D1C1A, 0xF2F0ED)
    public static let onTint = c(0xFFFFFF, 0x1D1C1A)
    public static let ok = c(0x1E7A46, 0x3FB56E)
    public static let bad = c(0xB42318, 0xFF6B5E)
    public static let muteIcon = c(0xB3AEA7, 0x5E5B56)
    /// H3: this device's card, always dark.
    public static let darkBar = c(0x1D1C1A, 0x2B2926)
    public static let darkBar2 = c(0x2B2926, 0x37342F)
    public static let onDark = c(0xF7F6F4, 0xF7F6F4)
    public static let onDark2 = c(0xBDB8B1, 0xBDB8B1)
    public static let sheet = c(0xFFFFFF, 0x1C1B19)
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// The black capsule button of the mockups (F1 "One shape", 50 pt high).
public struct PrimaryButton: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(Theme.onTint)
            .background(Capsule().fill(Theme.tint))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Capsule())
    }
}

/// The round grey bar buttons (pause, gear, back).
public struct RoundButton: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.label)
            .frame(minWidth: 36, minHeight: 36)
            .padding(.horizontal, 4)
            .background(Capsule().fill(Theme.cell).shadow(color: .black.opacity(0.08), radius: 2, y: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle().inset(by: -4))
    }
}
