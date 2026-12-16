import AppKit
import SwiftUI

/// Liquid Glass surface for the floating bubbles.
///
/// The panel itself is fully transparent — only these surfaces are drawn, so the
/// desktop shows through between messages. On macOS 26 this uses the real
/// `glassEffect`; older systems fall back to an `NSVisualEffectView`.
/// Set by `--snapshot`. Glass and vibrancy are composited by the window server
/// and come back empty from an offscreen `cacheDisplay`, so snapshots swap in a
/// flat approximation. This only affects the snapshot tool, never the real app.
enum SnapshotMode {
    nonisolated(unsafe) static var isActive = false
}

struct GlassSurface: ViewModifier {
    var cornerRadius: CGFloat = 14
    var material: NSVisualEffectView.Material = .hudWindow
    var shadowRadius: CGFloat = 8
    /// Adds a faint brand tint to the surface, so bubbles feel part of Claude
    /// Bro rather than generic system chrome.
    var tinted = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous) }

    func body(content: Content) -> some View {
        base(content)
            // Top highlight + hairline edge — the detail that reads as real glass.
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.35), .white.opacity(0.06), .clear],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.8)
            )
            .overlay(alignment: .top) {
                if tinted {
                    shape.fill(
                        LinearGradient(
                            colors: [Theme.secondary.opacity(0.10), .clear],
                            startPoint: .top, endPoint: .center))
                    .allowsHitTesting(false)
                }
            }
            .shadow(color: .black.opacity(0.20), radius: shadowRadius, y: shadowRadius * 0.35)
            .shadow(color: .black.opacity(0.06), radius: 1, y: 0.5)
    }

    @ViewBuilder
    private func base(_ content: Content) -> some View {
        if SnapshotMode.isActive {
            content
                .background(shape.fill(Color.white.opacity(0.12)))
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            content
                .background(VisualEffectBackground(material: material).clipShape(shape))
        }
    }
}

extension View {
    func glassSurface(cornerRadius: CGFloat = 14,
                      material: NSVisualEffectView.Material = .hudWindow,
                      shadowRadius: CGFloat = 8,
                      tinted: Bool = false) -> some View {
        modifier(GlassSurface(cornerRadius: cornerRadius,
                              material: material,
                              shadowRadius: shadowRadius,
                              tinted: tinted))
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}
