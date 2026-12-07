import SwiftUI
import AppKit

/// Provider icon: an SF Symbol name or an emoji / short text.
struct ProviderIconView: View {
    let icon: String
    var size: CGFloat = 14

    static func isSymbol(_ name: String) -> Bool {
        !name.isEmpty && NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    }

    var body: some View {
        Group {
            if Self.isSymbol(icon) {
                Image(systemName: icon).font(.system(size: size))
            } else {
                Text(icon.isEmpty ? "🌐" : icon).font(.system(size: size))
            }
        }
        .frame(width: size + 6, height: size + 6)
    }
}
