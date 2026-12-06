import SwiftUI

/// Menu bar icon: a ring that fills with overall progress, plus live speed while downloading.
struct MenuBarLabel: View {
    @Environment(DownloadStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let active = !store.downloading.isEmpty
        let ring = Self.ringImage(progress: active ? store.overallProgress : 0)
        let speed = Self.speedText(store.totalSpeed)
        // The speed is drawn into the image, so VoiceOver needs it spelled out. It goes on the
        // image too, in case the status item doesn't carry over the SwiftUI label.
        let description = active ? "\(AppInfo.name), downloading at \(Self.spokenSpeed(store.totalSpeed))" : AppInfo.name
        Image(nsImage: Self.described(active ? Self.labelImage(ring: ring, speed: speed) : ring, as: description))
            .accessibilityLabel(description)
            .onAppear { store.openMainWindow = { openWindow(id: "main") } }
    }

    private static func described(_ image: NSImage, as description: String) -> NSImage {
        image.accessibilityDescription = description
        return image
    }

    /// Speed in the units used elsewhere in the app: KB as a whole number, larger units with one decimal.
    static func speedText(_ bytesPerSecond: Double) -> String {
        let (number, unit) = scaledSpeed(bytesPerSecond)
        return "\(number) \(["KB", "MB", "GB", "TB"][unit])/s"
    }

    /// `speedText` with the units spelled out for VoiceOver, which reads "MB/s" letter by letter.
    static func spokenSpeed(_ bytesPerSecond: Double) -> String {
        let (number, unit) = scaledSpeed(bytesPerSecond)
        let name = ["kilobyte", "megabyte", "gigabyte", "terabyte"][unit]
        return "\(number) \(name)\(number == "1" ? "" : "s") per second"
    }

    /// The speed as a number in the largest unit that keeps it under 1000, and that unit's index.
    private static func scaledSpeed(_ bytesPerSecond: Double) -> (number: String, unit: Int) {
        var value = max(0, bytesPerSecond / 1024)
        var unit = 0
        // Step up before a value would need another digit ("1000 KB", "1000.0 MB").
        while value >= (unit == 0 ? 999.5 : 999.95), unit < 3 {
            value /= 1024
            unit += 1
        }
        return (String(format: unit == 0 ? "%.0f" : "%.1f", value), unit)
    }

    private static let speedFont = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)

    private static let speedAttributes: [NSAttributedString.Key: Any] = [
        .font: speedFont,
        .foregroundColor: NSColor.black,
    ]

    /// Wide enough for the longest speed in any unit.
    private static let speedWidth =
        ["KB", "MB", "GB", "TB"]
        .map { NSAttributedString(string: "999.9 \($0)/s", attributes: speedAttributes).size().width }
        .max() ?? 0

    /// The ring with the speed beside it, drawn into one image of fixed width. As text, the label
    /// is a status item title: its width follows the digits (frame and digit-width modifiers are
    /// dropped), which shifts the menu bar items to its left whenever the speed changes.
    static func labelImage(ring: NSImage, speed: String) -> NSImage {
        let text = NSAttributedString(string: speed, attributes: speedAttributes)
        let textSize = text.size()
        let gap: CGFloat = 5
        let height = max(ring.size.height, ceil(textSize.height))
        // Never narrower than the text itself, should a speed ever pass "999.9 TB/s".
        let size = NSSize(width: ring.size.width + gap + ceil(max(speedWidth, textSize.width)), height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            ring.draw(
                in: NSRect(
                    x: 0, y: (rect.height - ring.size.height) / 2,
                    width: ring.size.width, height: ring.size.height))
            // Line up the middle of the digits with the middle of the arrow, which sits 0.4pt above
            // the ring's center. Centering the whole line box leaves the digits low.
            let baseline = rect.midY + 0.4 - speedFont.capHeight / 2
            // Without .usesLineFragmentOrigin, the rect's origin is the baseline.
            text.draw(with: NSRect(x: ring.size.width + gap, y: baseline, width: textSize.width, height: 0))
            return true
        }
        image.isTemplate = true
        return image
    }

    static func ringImage(progress: Double) -> NSImage {
        // Debug builds add a dot at the lower right, so they can be told apart from the installed
        // app in the menu bar.
        #if DEBUG
            let dot: CGFloat = 6
        #else
            let dot: CGFloat = 0
        #endif
        let image = NSImage(size: NSSize(width: 17 + dot / 3, height: 17), flipped: false) { rect in
            let center = NSPoint(x: 8.5, y: rect.midY)
            let radius: CGFloat = 6.8
            // No ring while idle: only progress is drawn around the arrow.
            if progress > 0 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 360 * min(1, progress), clockwise: true)
                arc.lineWidth = 1.5
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            }
            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: center.x, y: center.y + 3.4))
            arrow.line(to: NSPoint(x: center.x, y: center.y - 2.6))
            arrow.move(to: NSPoint(x: center.x - 2.3, y: center.y - 0.3))
            arrow.line(to: NSPoint(x: center.x, y: center.y - 2.6))
            arrow.line(to: NSPoint(x: center.x + 2.3, y: center.y - 0.3))
            arrow.lineWidth = 1.4
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            NSColor.black.setStroke()
            arrow.stroke()
            if dot > 0 {
                // Cut out of the ring with a gap around it, so it stays visible.
                let spot = NSRect(x: rect.maxX - dot, y: 0, width: dot, height: dot)
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: spot.insetBy(dx: -1.5, dy: -1.5)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSColor.black.setFill()
                NSBezierPath(ovalIn: spot).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

struct MenuBarPopover: View {
    @Environment(DownloadStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // Failed downloads stay listed with their reason and what gets them going again, so a
        // failure isn't only a notification that's easy to miss. They come after the active ones,
        // so old failures never push a running download out of view.
        let active = store.items.filter { $0.status != .completed && $0.status != .failed }
        let listed = active + store.items.filter { $0.status == .failed }
        let recent = store.items.filter { $0.status == .completed }.prefix(3)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(AppInfo.name).fontWeight(.bold)
                Spacer()
                Text(store.subtitle).font(.system(size: 11)).foregroundStyle(Theme.text2).monospacedDigit()
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.text2)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .help("Quit \(AppInfo.name)")
                .accessibilityLabel("Quit \(AppInfo.name)")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            VStack(spacing: 0) {
                if listed.isEmpty {
                    Text("No active downloads.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 14)
                } else {
                    ForEach(listed.prefix(4)) { ActiveItem(download: $0) }
                }
            }
            .padding(.horizontal, 6)

            if !recent.isEmpty {
                Text("Recently finished")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text3)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                VStack(spacing: 0) {
                    ForEach(recent) { d in
                        HoverRow {
                            openRecent(d, inFinder: NSEvent.modifierFlags.contains(.command))
                        } content: {
                            HStack(spacing: 10) {
                                FileIcon(ext: "", kind: d.kind, width: 20, height: 25, band: 8, radius: 3)
                                Text(d.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(formatBytes(d.size ?? d.received)).font(.system(size: 11)).foregroundStyle(Theme.text2)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                        }
                        .help("Open — ⌘-click to show in Finder")
                        .contextMenu {
                            Button("Open") { openRecent(d, inFinder: false) }
                            Button("Show in Finder") { openRecent(d, inFinder: true) }
                            Button("Show in \(AppInfo.name)") {
                                store.reveal(d.id)
                                dismiss()
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
            }

            HStack(spacing: 6) {
                let running = !store.downloading.isEmpty
                PillButton(title: running ? "Pause All" : "Resume All", height: 26, fontSize: 12, expand: true) {
                    running ? store.pauseAll() : store.resumeAll()
                }
                PillButton(title: "Add Link…", height: 26, fontSize: 12, expand: true) {
                    dismiss()
                    store.requestAdd()
                }
                PillButton(title: "Open \(AppInfo.name)", prominent: true, height: 26, fontSize: 12, expand: true) {
                    dismiss()
                    store.showMainWindow()
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .overlay(alignment: .top) { Rectangle().fill(Theme.sep).frame(height: 0.5) }
        }
        .font(.system(size: 13))
        .foregroundStyle(Theme.text)
        .frame(width: 320)
    }

    /// Opens a finished download, or shows it in Finder. Opening something still being unpacked
    /// waits on Haul, so that shows it there with its progress, as does a file that's gone.
    private func openRecent(_ d: Download, inFinder: Bool) {
        // The live item: the row's copy may predate an unpack that has since started or finished.
        let live = store.items.first { $0.id == d.id } ?? d
        if inFinder {
            store.revealInFinder(live)
        } else if live.extracting || store.fileOnDisk(live) == nil {
            store.reveal(d.id)
        } else {
            store.open(live)
        }
        dismiss()
    }
}

private struct ActiveItem: View {
    @Environment(DownloadStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let download: Download
    @State private var hovering = false

    var body: some View {
        let d = download
        let failed = d.status == .failed
        let action = Self.action(for: d)
        HStack(spacing: 10) {
            FileIcon(ext: "", kind: d.kind, width: 20, height: 25, band: 8, radius: 3)
            VStack(alignment: .leading, spacing: 3) {
                Text(d.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                ThinProgressBar(
                    value: d.progress, fill: d.status == .downloading ? Theme.accent : failed ? Theme.red : Theme.text3, height: 3)
                Text(statusLine(d, queuePosition: store.queuePosition(d.id)))
                    .font(.system(size: 10.5))
                    .foregroundStyle(failed ? Theme.red : Theme.text2)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Button {
                guard action.leavesPopover else { return store.advance(d.id) }
                // Close the popover first, and wait until it's gone, or the alert or window comes
                // up behind it.
                dismiss()
                DispatchQueue.main.async {
                    // Restarting deletes the partial file, so it isn't one click away here: Haul
                    // shows the download with its Restart Download button and the reason.
                    d.issue == .fileChanged ? store.reveal(d.id) : store.advance(d.id)
                }
            } label: {
                Image(systemName: action.symbol)
                    .font(.system(size: 7.5, weight: .heavy))
                    .frame(width: 20, height: 20)
                    .overlay(Circle().strokeBorder(failed ? Theme.red : Theme.text3, lineWidth: 1.2))
                    .contentShape(Circle())
            }
            .buttonStyle(.pressable)
            .help(action.title)
            .accessibilityLabel(action.title)
        }
        // The full name or error, which the row cuts short.
        .help(failed ? "\(d.name)\n\(statusLine(d))" : d.name)
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? Theme.hover : .clear))
        .onHover { hovering = $0 }
    }

    /// The row's button, which runs `DownloadStore.advance`: for a failed download, what it
    /// needs to go again, as in the inspector. `leavesPopover` when that happens in an alert or
    /// the main window.
    private static func action(for d: Download) -> (symbol: String, title: String, leavesPopover: Bool) {
        switch (d.status, d.issue) {
        case (.downloading, _): ("pause.fill", "Pause", false)
        case (.failed, .signIn): ("key.fill", "Sign In…", true)
        case (.failed, .linkExpired): ("link", "Update Link…", true)
        case (.failed, .fileChanged): ("arrow.counterclockwise", "Restart Download…", true)
        case (.failed, nil): ("arrow.clockwise", "Retry", false)
        case (.queued, _): ("play.fill", "Start Now", false)
        case (.paused, _), (.completed, _): ("play.fill", "Resume", false)
        }
    }
}

private struct HoverRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content
                .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? Theme.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Right-click (or Control-click) on the menu bar icon shows app-level actions, which are otherwise
/// out of reach when the window is closed and the Dock icon is hidden.
/// `MenuBarExtra` has no context menu of its own, so catch the click on its status bar window.
enum MenuBarContextMenu {
    static func install() {
        NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control),
                let window = event.window, window.className == "NSStatusBarWindow",
                let view = window.contentView
            else { return event }
            // Close the popover if it's open, so it doesn't stay up under the menu.
            for w in NSApp.windows where w.isVisible && w.className.contains("MenuBarExtra") { w.close() }
            // No key equivalents: they don't reach Haul while it has no window and no Dock icon.
            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.addItem(withTitle: "Settings…", action: #selector(Actions.settings), keyEquivalent: "").target = Actions.shared
            let update = menu.addItem(withTitle: "Check for Updates…", action: #selector(Actions.checkForUpdates), keyEquivalent: "")
            update.target = Actions.shared
            update.isEnabled = Updater.shared.canCheckNow
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit \(AppInfo.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            let button = view as? NSButton
            button?.highlight(true)
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4), in: view)
            button?.highlight(false)
            return nil  // Don't also open the popover.
        }
    }

    private final class Actions: NSObject {
        static let shared = Actions()

        @objc func settings() { SettingsWindow.shared.show() }

        @objc func checkForUpdates() { Updater.shared.checkNow() }
    }
}
