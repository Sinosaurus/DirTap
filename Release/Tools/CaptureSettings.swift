import AppKit
import ImageIO
import UniformTypeIdentifiers

@main
struct CaptureSettings {
    @MainActor
    static func main() throws {
        let group = CommandLine.arguments[1]
        precondition(group.hasPrefix("group.local.mactools.DirTapCapture."))
        guard let preferences = MenuPreferences.shared else { throw CocoaError(.fileWriteNoPermission) }
        defer {
            preferences.removePersistentDomain(forName: group)
            if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        }

        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        guard let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
              let icon = NSImage(contentsOf: iconURL) else { throw CocoaError(.fileReadNoSuchFile) }
        app.applicationIconImage = icon

        let controller = SettingsWindowController()
        guard let window = controller.window, let frame = window.contentView?.superview else {
            throw CocoaError(.coderInvalidValue)
        }
        // The window has a real AppKit title bar and real controls. Keep it outside the visible desktop.
        window.setFrameOrigin(NSPoint(x: -20_000, y: -30_000))
        window.orderBack(nil)
        for language in [L10n.Language.zhHans, .english] {
            try L10n.setLanguage(language)
            window.appearance = NSAppearance(named: language == .zhHans ? .aqua : .darkAqua)
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            guard L10n.text("help.menu") != "help.menu",
                  window.title == L10n.text("settings.title", L10n.brand),
                  L10n.brand == (language == .zhHans ? "顺手开" : "DirTap") else {
                throw NSError(domain: "DirTapCapture", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Rebuild DirTap.app with the current localized settings and help resources."])
            }
            frame.layoutSubtreeIfNeeded()
            guard let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else {
                throw CocoaError(.coderInvalidValue)
            }
            frame.cacheDisplay(in: frame.bounds, to: bitmap)
            guard let image = bitmap.cgImage else { throw CocoaError(.coderInvalidValue) }
            try writePNG(image, windowSize: frame.bounds.size, dark: language == .english,
                         to: output.appendingPathComponent(language.rawValue + ".png"))
            if CommandLine.arguments.dropFirst(3).contains("--check-compact") {
                let regular = window.contentLayoutRect.size
                try captureCompact(window: window, language: language, output: output)
                window.setContentSize(regular)
            }
        }
    }

    @MainActor
    private static func captureCompact(window: NSWindow, language: L10n.Language, output: URL) throws {
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, scroll.contentView.bounds.height > 1,
               !scroll.isHiddenOrHasHiddenAncestor, scroll.documentView != nil { return scroll }
            return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        func failure(_ message: String) -> NSError {
            NSError(domain: "DirTapCompactTest", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        let expected = NSSize(width: 320, height: 280)
        guard window.contentMinSize == expected else {
            throw failure("Expected minimum content size \(expected), actual \(window.contentMinSize)")
        }
        window.setContentSize(expected)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let content = window.contentView, content.bounds.size == window.contentMinSize else {
            throw failure("Expected minimum content size \(window.contentMinSize); got \(String(describing: window.contentView?.bounds.size))")
        }
        guard let scroll = scrollView(in: content), let document = scroll.documentView else {
            throw failure("No scroll view found in the compact settings content")
        }
        let visible = scroll.contentView
        let travel = document.bounds.height - visible.bounds.height
        guard travel > 0, document.bounds.width <= visible.bounds.width + 1 else {
            throw failure("Expected vertical scrolling and no horizontal overflow: document \(document.bounds), viewport \(visible.bounds)")
        }
        for (name, offset) in [("top", CGFloat.zero), ("bottom", travel)] {
            let y = document.isFlipped ? offset : travel - offset
            visible.scroll(to: CGPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(visible)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            guard abs(visible.bounds.minY - y) <= 1 else {
                throw failure("Unable to reach \(name): expected offset \(y), viewport \(visible.bounds)")
            }
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                throw failure("Could not capture the compact settings content: \(content.bounds)")
            }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            guard let image = bitmap.cgImage else { throw CocoaError(.coderInvalidValue) }
            try writePNG(image, windowSize: content.bounds.size, dark: language == .english,
                         to: output.appendingPathComponent(language.rawValue + "-" + name + ".png"))
        }
        print("PASS UI-02", language.rawValue, Int(content.bounds.width), "×", Int(content.bounds.height),
              "scroll travel", Int(travel))
    }

    private static func writePNG(_ window: CGImage, windowSize: CGSize, dark: Bool, to url: URL) throws {
        let width = 1440, height = 900
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: width * 4, space: space,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw CocoaError(.coderInvalidValue)
        }
        canvas.setFillColor(red: dark ? 0.14 : 0.90, green: dark ? 0.16 : 0.92,
                            blue: dark ? 0.17 : 0.92, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let scale = min(2, (CGFloat(width) - 88) / windowSize.width, (CGFloat(height) - 88) / windowSize.height)
        let size = CGSize(width: windowSize.width * scale, height: windowSize.height * scale)
        let frame = CGRect(x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2,
                           width: size.width, height: size.height)
        // AppKit supplies the window content. The window server normally clips its corners and casts its shadow.
        let outline = CGPath(roundedRect: frame, cornerWidth: 20, cornerHeight: 20, transform: nil)
        canvas.saveGState()
        canvas.setShadow(offset: CGSize(width: 0, height: -4), blur: 18,
                         color: CGColor(gray: 0, alpha: dark ? 0.4 : 0.16))
        canvas.addPath(outline)
        canvas.fillPath()
        canvas.restoreGState()
        canvas.addPath(outline)
        canvas.clip()
        canvas.draw(window, in: frame)
        guard let image = canvas.makeImage(),
              let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(file, image, nil)
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
    }
}
