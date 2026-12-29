import SwiftUI

extension Color {
    static let room = Color(white: 0.07), panel = Color(white: 0.125), raised = Color(white: 0.19), edge = Color(white: 0.26)
    static let quiet = Color(white: 0.66)
    static let shutterRed = Color(red: 0.88, green: 0.20, blue: 0.16)
    static let warning = Color(red: 1, green: 0.72, blue: 0.42), sharp = Color(red: 0.36, green: 0.90, blue: 0.48)
}

struct BigButton: View {
    let label: String, prominent: Bool, action: () -> Void
    init(_ label: String, prominent: Bool = false, action: @escaping () -> Void) {
        self.label = label; self.prominent = prominent; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 18).frame(height: 38)
                .foregroundStyle(prominent ? Color.black : .white)
                .background(prominent ? Color.white : .raised, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(Pressable())
    }
}

struct SmallButton: View {
    let label: String, icon: String?, action: () -> Void
    init(_ label: String, icon: String? = nil, action: @escaping () -> Void) {
        self.label = label; self.icon = icon; self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
                Text(label).font(.system(size: 13, weight: .medium)).fixedSize()
            }
            .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 30)
            .background(Color.raised, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }.buttonStyle(Pressable())
    }
}

struct TextLink: View {
    let label: String, action: () -> Void
    init(_ label: String, action: @escaping () -> Void) { self.label = label; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 13)).underline().foregroundStyle(Color.quiet).contentShape(Rectangle())
        }.buttonStyle(Pressable())
    }
}

/// Dims while pressed and brightens under the pointer, so every control answers the same way.
struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
    private struct Face: View {
        let configuration: Configuration
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label.opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
                .brightness(over && enabled ? 0.07 : 0).onHover { over = $0 }
        }
    }
}

/// A header switch that says in words whether it is on.
struct HeaderSwitch: View {
    let title: String, icon: String, on: Bool, help: String, action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                Text(title).font(.system(size: 13, weight: .medium)).fixedSize()
            }
            .foregroundStyle(on ? Color.black : Color.quiet)
            .padding(.horizontal, 10).frame(height: 28)
            .background(on ? Color.white : .panel, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }
        .buttonStyle(Pressable()).help(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct IconSwitch: View {
    let icon: String, name: String, key: String, on: Bool, action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? Color.white : .quiet)
                .frame(width: 32, height: 28).background(on ? Color.edge : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(Pressable()).help("\(name) (\(key))").accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}
