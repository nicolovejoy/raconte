import SwiftUI
#if os(macOS)
import AppKit
#endif

/// A build that is not Production says so on every screen. The owner once pasted a real
/// entry into the Development library: About was the only place that told the two apps
/// apart. Production shows nothing.
///
/// A strip above everything, in a fixed colour on a fixed background so it reads the
/// same over the paper screens and the near-black capture screen. On the Mac the Dock
/// icon is stamped too, because the mistake is made at the Dock before a window is read.
struct EnvironmentMarkerModifier: ViewModifier {
    let marker: LibraryFolder.Marker?

    /// Fixed, so each Mac column can clear exactly this much (`markerClearance`).
    static let stripHeight: CGFloat = 22

    private func strip(_ marker: LibraryFolder.Marker) -> some View {
        Text(marker.banner)
            .font(TypeRole.label.font.weight(.bold))
            .foregroundStyle(Color.black)
            .frame(maxWidth: .infinity)
            .frame(height: Self.stripHeight)
            .background(Color.orange)
            .accessibilityIdentifier("environment.marker")
    }

    func body(content: Content) -> some View {
        if let marker {
            #if os(macOS)
            // The toolbar belongs to the window, so the strip sits under it as a
            // safe-area view; each column clears it for itself (`markerClearance`).
            content
                .safeAreaInset(edge: .top, spacing: 0) { strip(marker) }
                .task { DockStamp.apply(marker.dock) }
            #else
            // Each column owns its navigation bar here, and a safe-area view around the
            // split view covered the bar's buttons. Above it, the strip takes the status
            // bar's place and the bars sit below.
            VStack(spacing: 0) {
                strip(marker)
                content
            }
            #endif
        } else {
            content
        }
    }
}

extension View {
    /// Marks the window when this build opens a test library; nothing on Production.
    func environmentMarker(_ marker: LibraryFolder.Marker? = AppContainer.libraryKind.marker) -> some View {
        modifier(EnvironmentMarkerModifier(marker: marker))
    }
}

extension View {
    /// Each Mac column's room for the strip. On the Mac a `NavigationSplitView` insets
    /// neither column for a safe-area view placed around it: the strip covered the
    /// sidebar's first row and the top of the detail. Putting the strip in a `VStack`
    /// above the split view left a blank toolbar-high band over the detail instead.
    @ViewBuilder func markerClearance(_ marker: LibraryFolder.Marker? = AppContainer.libraryKind.marker) -> some View {
        #if os(macOS)
        if marker != nil {
            safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: EnvironmentMarkerModifier.stripHeight)
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(macOS)
/// The running app's Dock icon with a band across its lower third. It lasts while the
/// app runs; the icon in Finder is untouched.
@MainActor
enum DockStamp {
    static func apply(_ text: String) {
        guard let base = NSApp.applicationIconImage, let stamped = stamped(base, text: text) else { return }
        NSApp.applicationIconImage = stamped
    }

    static func stamped(_ base: NSImage, text: String, side: Int = 512) -> NSImage? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let size = CGFloat(side)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }

        base.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        let band = NSRect(x: size * 0.06, y: size * 0.10, width: size * 0.88, height: size * 0.30)
        NSColor.systemOrange.setFill()
        NSBezierPath(roundedRect: band, xRadius: size * 0.08, yRadius: size * 0.08).fill()

        // Shrink long text ("LOCAL") to the band; `.system(size:)` is regular weight, so
        // the weight is stated.
        var pointSize = band.height * 0.78
        var attributes: [NSAttributedString.Key: Any] = [:]
        var textSize = NSSize.zero
        repeat {
            attributes = [.font: NSFont.systemFont(ofSize: pointSize, weight: .heavy),
                          .foregroundColor: NSColor.black]
            textSize = (text as NSString).size(withAttributes: attributes)
            pointSize -= 4
        } while textSize.width > band.width * 0.9 && pointSize > 8
        (text as NSString).draw(at: NSPoint(x: band.midX - textSize.width / 2,
                                            y: band.midY - textSize.height / 2),
                                withAttributes: attributes)

        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(rep)
        return image
    }
}
#endif
