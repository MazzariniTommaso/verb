import AppKit
import Combine
import SwiftUI
import VerbCore
import VerbEngine

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var model: AppModel?
    var window: NSWindow?
    private var pageWatch: AnyCancellable?
    private var meetingWatch: AnyCancellable?
    var overlay: OverlayPanel?
    let hover = OverlayHover()
    let room = OverlayRoom()
    var menuBar: MenuBarController?
    var notesWindow: NSWindow?
    private let notesDelegate = NotesWindowDelegate()
    var hideTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launch = DispatchTime.now()
        let arguments = CommandLine.arguments
        // A tool flag without its file would otherwise start a second Verb, keys and microphone included.
        for flag in ["--render-snapshots", "--probe-fields", "--check-notepad", "--check-welcome", "--check-window", "--check-overlay", "--measure-frames", "--data-dir"] {
            if let index = arguments.firstIndex(of: flag), index + 1 >= arguments.count || arguments[index + 1].hasPrefix("--") {
                FileHandle.standardError.write(Data("\(flag) needs a path after it.\n".utf8)); exit(64)
            }
        }
        if let index = arguments.firstIndex(of: "--render-snapshots"), index + 1 < arguments.count {
            Snapshots.render(to: URL(fileURLWithPath: arguments[index + 1])); NSApp.terminate(nil); return
        }
        if let index = arguments.firstIndex(of: "--probe-fields"), index + 1 < arguments.count {
            FieldProbe.run(output: URL(fileURLWithPath: arguments[index + 1]), wake: arguments.contains("--wake")); return
        }
        if let index = arguments.firstIndex(of: "--check-notepad"), index + 1 < arguments.count {
            NotepadCheck.run(self, output: URL(fileURLWithPath: arguments[index + 1])); return
        }
        if let index = arguments.firstIndex(of: "--check-window"), index + 1 < arguments.count {
            WindowCheck.run(self, output: URL(fileURLWithPath: arguments[index + 1])); return
        }
        if let index = arguments.firstIndex(of: "--check-overlay"), index + 1 < arguments.count {
            OverlayCheck.run(self, output: URL(fileURLWithPath: arguments[index + 1])); return
        }
        if let index = arguments.firstIndex(of: "--check-welcome"), index + 1 < arguments.count {
            WelcomeCheck.run(self, output: URL(fileURLWithPath: arguments[index + 1])); return
        }
        if let index = arguments.firstIndex(of: "--measure-frames"), index + 1 < arguments.count {
            FrameProbe.run(output: URL(fileURLWithPath: arguments[index + 1])); return
        }
        let launchedAtLogin = Self.launchedAsLoginItem()
        let dataDirectory = arguments.firstIndex(of: "--data-dir").flatMap { $0 + 1 < arguments.count ? URL(fileURLWithPath: arguments[$0 + 1]) : nil }
        if let dataDirectory { Secrets.useProfile(dataDirectory) }
        do { model = try AppModel(dataDirectory: dataDirectory) }
        catch {
            // The settings, and so the chosen language, are what couldn't be read: the Mac's language it is.
            let t = Lang(language: Locale.preferredLanguages.first?.hasPrefix("it") == true ? .italian : .english)
            let alert = NSAlert(); alert.messageText = t("Verb can’t open its data", "Verb non riesce ad aprire i suoi dati"); alert.informativeText = t.message(error.localizedDescription)
            alert.addButton(withTitle: t("Quit Verb", "Esci da Verb"))
            alert.runModal(); NSApp.terminate(nil); return
        }
        guard let model else { return }
        // The audio system's first use is slow: paid now, off the main thread, so the first dictation doesn't wait for it.
        Task.detached(priority: .utility) { let took = AudioWarmUp.run(); await StartLog.warmedUp(took: took, launch: launch) }
        applyAppearance()
        // The first time, the window opens on the welcome; `--welcome` shows it again.
        // A welcome left part way carries on from where it was.
        if arguments.contains("--welcome") { model.welcome = .hello }
        else if !model.settings.onboardingComplete { model.welcome = model.welcomeResume }

        let window = makeMainWindow(model)
        window.setFrameAutosaveName("VerbMainWindow"); window.center()
        // A size saved on a larger screen, or before the limits, comes within them.
        window.keep(within: Self.mainLimits)
        self.window = window
        measureWindowButtons()
        // On another screen, or one that changed, each window takes the limits it has room for.
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeScreenNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepWindowsWithinLimits() }
        }
        // A display connected, removed or set to another resolution: the windows fit again, and the
        // overlay goes where it now belongs.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepWindowsWithinLimits(); self?.placeOverlayAgain() }
        }

        overlay = makeOverlayPanel(model)

        let menuBar = MenuBarController(model: model)
        menuBar.showWindow = { [weak self] in self?.showMainWindow() }
        menuBar.showPage = { [weak self] page in self?.show(page) }
        menuBar.showNotepad = { [weak self] in self?.toggleNotepad(forceOpen: true) }
        self.menuBar = menuBar

        model.showWindow = { [weak self] in self?.showMainWindow() }
        model.windowInView = { [weak self] in NSApp.isActive && self?.window?.isVisible == true && self?.window?.isMiniaturized == false }
        model.phaseChanged = { [weak self] in self?.updateOverlay() }
        model.flashOutcome = { [weak self] in self?.flashOverlay() }
        model.menuChanged = { [weak self] in self?.menuBar?.refreshIcon() }
        model.toggleNotepad = { [weak self] in self?.toggleNotepad() }
        model.interfaceChanged = { [weak self] in self?.applyAppearance(); self?.installMainMenu(); self?.menuBar?.refreshIcon(); self?.titleWindow() }
        // The window says which page it shows, for VoiceOver and the Window menu.
        // A meeting being recorded or written keeps the overlay in view; its end lets it go.
        meetingWatch = model.$meeting.sink { [weak self] _ in DispatchQueue.main.async { self?.updateOverlay() } }
        pageWatch = model.$page.sink { [weak self] page in DispatchQueue.main.async { self?.titleWindow(page) } }
        // Increase Contrast switched on or off while Verb runs.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyAppearance() }
        }
        installMainMenu()

        // At login, and with --background, Verb waits in the menu bar. It still opens the
        // window when something needed for dictation is missing, so setup is never hidden.
        let quiet = arguments.contains("--background") || launchedAtLogin
        if quiet && model.readyForBackground { NSApp.setActivationPolicy(.accessory) } else { showMainWindow() }
        placeOverlayAgain()
    }

    /// The panel that holds the overlay. It fits around the overlay, whose size depends on what it shows.
    func makeOverlayPanel(_ model: AppModel) -> OverlayPanel {
        let panel = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: Sizing.overlayWidth, height: Sizing.overlayHeight), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; panel.isMovableByWindowBackground = true
        let host = OverlayHostingView(rootView: OverlayRoot(meter: model.meter, room: room) { [weak self] size in DispatchQueue.main.async { self?.fitOverlay(to: size) } }
            .environmentObject(model).environmentObject(hover))
        host.hover = hover
        // The panel is sized and placed only by fitOverlay: left to AppKit it grows from its top edge, off the screen.
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    /// The main window from half a laptop's screen, so it tiles beside another app, to the size
    /// past which a page only gains empty margins. The notepad, smaller, floats over other apps.
    static let mainLimits = WindowLayout.Limits(min: CGSize(width: Sizing.windowMinWidth, height: Sizing.windowMinHeight), max: CGSize(width: Sizing.windowMaxWidth, height: Sizing.windowMaxHeight))
    static let notepadLimits = WindowLayout.Limits(min: CGSize(width: Sizing.notepadMinWidth, height: Sizing.notepadMinHeight), max: CGSize(width: Sizing.notepadMaxWidth, height: Sizing.notepadMaxHeight))

    func keepWindowsWithinLimits() {
        window?.keep(within: Self.mainLimits)
        notesWindow?.keep(within: Self.notepadLimits)
    }

    /// The window with the sidebar and the pages, or the welcome while it is on.
    func makeMainWindow(_ model: AppModel) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 780), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Verb"; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.backgroundColor = NSPalette.surfacePage
        window.isReleasedWhenClosed = false; window.delegate = self
        // The green button makes it as large as it may be, rather than full screen past its largest.
        window.collectionBehavior.insert(.fullScreenNone)
        // The window takes its smallest and largest sizes from its view, which holds the limits;
        // not its ideal size, or SwiftUI would shrink the window to its minimum.
        let content = NSHostingController(rootView: MainView().environmentObject(model).frame(limits: Self.mainLimits))
        content.sizingOptions = [.minSize, .maxSize]
        // The view runs under the title bar, so its limits are the whole window's.
        content.safeAreaRegions = []
        window.contentViewController = content
        window.setContentSize(NSSize(width: 1080, height: 780))
        window.keep(within: Self.mainLimits)
        return window
    }

    /// True when macOS opened Verb as a login item rather than because someone launched it.
    static func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// Light or Dark as chosen; with Increase Contrast on, their stronger versions.
    func applyAppearance() {
        let more = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        switch model?.settings.interfaceOptions.appearance ?? .automatic {
        case .automatic: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: more ? .accessibilityHighContrastAqua : .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: more ? .accessibilityHighContrastDarkAqua : .darkAqua)
        }
    }

    func installMainMenu() {
        guard let model else { return }
        let t = model.lang
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: t("About Verb", "Informazioni su Verb"), action: #selector(about), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: t("Settings…", "Impostazioni…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: t("Hide Verb", "Nascondi Verb"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: t("Hide Others", "Nascondi altre"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: t("Show All", "Mostra tutte"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: t("Quit Verb", "Esci da Verb"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem(); appItem.submenu = appMenu; main.addItem(appItem)

        let editMenu = NSMenu(title: t("Edit", "Composizione"))
        for (title, action, key) in [(t("Undo", "Annulla"), Selector(("undo:")), "z"), (t("Redo", "Ripeti"), Selector(("redo:")), "Z"), (t("Cut", "Taglia"), #selector(NSText.cut(_:)), "x"),
                                     (t("Copy", "Copia"), #selector(NSText.copy(_:)), "c"), (t("Paste", "Incolla"), #selector(NSText.paste(_:)), "v"), (t("Select All", "Seleziona tutto"), #selector(NSText.selectAll(_:)), "a")] {
            editMenu.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        let editItem = NSMenuItem(); editItem.submenu = editMenu; main.addItem(editItem)

        let viewMenu = NSMenu(title: t("View", "Vista"))
        let sidebarItem = viewMenu.addItem(withTitle: t("Show Only Icons in Sidebar", "Mostra solo le icone nella barra laterale"), action: #selector(toggleSidebar(_:)), keyEquivalent: "s")
        sidebarItem.keyEquivalentModifierMask = [.control, .command]; sidebarItem.target = self
        let viewItem = NSMenuItem(); viewItem.submenu = viewMenu; main.addItem(viewItem)

        // Every page from the keyboard, ⌘1 to ⌘8, in the sidebar's order.
        let goMenu = NSMenu(title: t("Go", "Vai"))
        for (index, page) in Page.allCases.enumerated() {
            let item = goMenu.addItem(withTitle: page.title(t), action: #selector(goToPage(_:)), keyEquivalent: "\(index + 1)")
            item.target = self; item.tag = index
        }
        let goItem = NSMenuItem(); goItem.submenu = goMenu; main.addItem(goItem)

        // Cmd-W closes the window; Verb keeps running in the menu bar.
        let windowMenu = NSMenu(title: t("Window", "Finestra"))
        windowMenu.addItem(withTitle: t("Close Window", "Chiudi la finestra"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: t("Minimize", "Contrai"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: t("Zoom", "Ridimensiona"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        let windowItem = NSMenuItem(); windowItem.submenu = windowMenu; main.addItem(windowItem)

        let helpMenu = NSMenu(title: t("Help", "Aiuto"))
        helpMenu.addItem(withTitle: t("Take the Tour", "Fai il tour"), action: #selector(takeTour), keyEquivalent: "").target = self
        helpMenu.addItem(withTitle: t("Welcome to Verb…", "Introduzione a Verb…"), action: #selector(showWelcome), keyEquivalent: "").target = self
        helpMenu.addItem(.separator())
        helpMenu.addItem(withTitle: t("Report a Problem…", "Segnala un problema…"), action: #selector(reportProblem), keyEquivalent: "").target = self
        let helpItem = NSMenuItem(); helpItem.submenu = helpMenu; main.addItem(helpItem)

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
        NSApp.helpMenu = helpMenu
    }

    /// Bumped whenever the overlay is asked to show, so a fade-out that finishes late never hides a new session.
    private var overlayGeneration = 0
    /// The screen the overlay stands on for the session on show: chosen as it appears and kept until it hides.
    var sessionScreen: NSScreen?
    /// What the overlay last said it needs, kept for when it is placed before it says so again.
    private var overlaySize: CGSize?
    func updateOverlay() {
        guard let model else { return }
        hideTask?.cancel()
        menuBar?.refreshIcon()
        if model.busy || model.meetingActive {
            overlayGeneration += 1
            showOverlay(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        } else {
            scheduleHide()
        }
    }

    /// Shows the last outcome for a moment although nothing runs, as after the copy key.
    func flashOverlay() {
        guard let model, !model.busy else { return }
        hideTask?.cancel()
        overlayGeneration += 1
        showOverlay(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        scheduleHide()
    }

    /// The overlay appears, or goes on showing: on the screen chosen as it first appeared, wherever
    /// the pointer or the window goes meanwhile.
    func showOverlay(reduceMotion: Bool) {
        guard let overlay else { return }
        if sessionScreen == nil || !NSScreen.screens.contains(where: { $0 === sessionScreen }) {
            sessionScreen = chooseScreen()
            if let screen = sessionScreen { room.visible = screen.visibleFrame.size }
            placeOverlay(on: sessionScreen)
            hover.inside = overlay.frame.contains(NSEvent.mouseLocation)
        }
        if !overlay.isVisible {
            overlay.alphaValue = 0
            overlay.orderFrontRegardless()
            // It fades in where it stays: the panel changes size with what it shows, and a rise would fight that.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = reduceMotion ? Motion.fast : Motion.slow; context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                overlay.animator().alphaValue = 1
            }
        } else {
            NSAnimationContext.runAnimationGroup { context in context.duration = Motion.fast; overlay.animator().alphaValue = 1 }
        }
    }

    /// The screen of the window being written in, else the one under the pointer (see OverlayScreen).
    private func chooseScreen() -> NSScreen? {
        let screens = NSScreen.screens, window = model?.overlayWindow
        model?.overlayWindow = nil
        return OverlayScreen.index(window: window, pointer: NSEvent.mouseLocation, screens: screens.map(\.frame)).map { screens[$0] } ?? NSScreen.main
    }
    /// Where the overlay goes on a screen: above the Dock. It is never dragged.
    private func placeOverlay(on screen: NSScreen?) {
        guard let overlay, let screen else { return }
        overlay.level = .floating
        overlay.hasShadow = true
        overlay.isMovableByWindowBackground = false
        position(overlay, on: screen, size: overlaySize ?? overlay.frame.size)
    }
    /// The panel's frame for a size: centred above the Dock, always inside the screen (see OverlayScreen.frame).
    private func position(_ overlay: NSPanel, on screen: NSScreen, size: CGSize) {
        overlay.setFrame(OverlayScreen.frame(size: size, visible: screen.visibleFrame, gap: OverlayScreen.gap(visible: screen.visibleFrame, screen: screen.frame)), display: true)
        overlay.invalidateShadow()
    }
    /// A display came or went: the overlay goes where it now belongs.
    func placeOverlayAgain() {
        guard let session = sessionScreen else { return }
        sessionScreen = NSScreen.screens.contains { $0 === session } ? session : chooseScreen()
        if let screen = sessionScreen { room.visible = screen.visibleFrame.size }
        placeOverlay(on: sessionScreen)
    }

    private func scheduleHide() {
        guard let overlay else { return }
        let generation = overlayGeneration
        hideTask = Task { [weak self, weak overlay] in
            // The level of what it shows decides how long it stays (EventLevel): a choice stays until
            // it is answered or no longer on offer, and from a sentence up the pointer holds it.
            @MainActor func level() -> EventLevel? { self?.model.map { EventLevel.of($0.overlayFacts()) } }
            if let seconds = level()?.seconds { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            while !Task.isCancelled, let now = level(), now.seconds == nil || (now.heldUnderPointer && self?.hover.inside == true) {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            guard !Task.isCancelled, let self, let overlay, generation == self.overlayGeneration else { return }
            // A meeting being recorded or written stays in view, with what has ended said.
            if self.model?.meetingActive == true {
                self.model?.messageSaid = true; self.model?.pendingSuggestion = nil
                return
            }
            self.sessionScreen = nil
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = Motion.base; context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                overlay.animator().alphaValue = 0
            }, completionHandler: { Task { @MainActor in
                guard generation == self.overlayGeneration else { return }
                overlay.orderOut(nil)
                // A suggestion not answered in time waits on the Dictionary page.
                self.model?.messageSaid = true; self.model?.pendingSuggestion = nil
            } })
        }
    }

    /// Fits the panel around the overlay as its size changes, and puts it back where it belongs if it is anywhere else.
    /// The panel is as large as the new shape at once, so the shape grows into room that is already
    /// there. A smaller one waits until the old shape has finished leaving, which the panel's edge
    /// would otherwise cut short.
    func fitOverlay(to reported: CGSize) {
        // Whole points, rounded up: a fraction rounded down would clip the last pixel of the overlay.
        let size = CGSize(width: reported.width.rounded(.up), height: reported.height.rounded(.up))
        if size.width >= 1, size.height >= 1 { overlaySize = size }
        guard let overlay, size.width >= 1, size.height >= 1, let screen = sessionScreen ?? overlay.screen else { return }
        shrinkTask?.cancel(); shrinkTask = nil
        let current = overlay.frame.size, moving = overlay.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let held = CGSize(width: max(size.width, current.width), height: max(size.height, current.height))
        guard moving, held != size else { fit(overlay, on: screen, to: size); return }
        fit(overlay, on: screen, to: held)
        shrinkTask = Task { [weak self, weak overlay] in
            try? await Task.sleep(nanoseconds: UInt64((Motion.base + 0.05) * 1_000_000_000))
            guard !Task.isCancelled, let self, let overlay else { return }
            self.fit(overlay, on: screen, to: size)
        }
    }
    private var shrinkTask: Task<Void, Never>?
    private func fit(_ overlay: NSPanel, on screen: NSScreen, to size: CGSize) {
        let visible = screen.visibleFrame
        let target = OverlayScreen.frame(size: size, visible: visible, gap: OverlayScreen.gap(visible: visible, screen: screen.frame)), frame = overlay.frame
        guard abs(frame.minX - target.minX) > 0.5 || abs(frame.minY - target.minY) > 0.5 || abs(frame.width - target.width) > 0.5 || abs(frame.height - target.height) > 0.5 else { return }
        position(overlay, on: screen, size: size)
    }

    /// The notepad over the other apps. ⌃⌥N opens it where it was left, brings it back from the
    /// Dock when minimised, brings it forward when another window is in front, and closes it
    /// when it is the one in front. Its own buttons close, minimise and zoom it like any window.
    func toggleNotepad(forceOpen: Bool = false) {
        guard let model else { return }
        let window = notesWindow ?? makeNotesWindow(model)
        notesWindow = window
        window.title = model.lang("Notepad", "Blocco note")
        // While the notepad is open Verb has its Dock icon, where a minimised notepad waits.
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized {
            NSApp.activate(ignoringOtherApps: true)
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
            return
        }
        if !forceOpen, window.isVisible, window.isKeyWindow, NSApp.isActive { window.performClose(nil); return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func makeNotesWindow(_ model: AppModel) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        // The title bar takes the paper's colour; the title stays, centred, as in any window.
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSPalette.surfaceRaised
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace, .fullScreenNone]
        let content = NSHostingController(rootView: NotesPanelView().environmentObject(model).frame(limits: Self.notepadLimits))
        content.sizingOptions = [.minSize, .maxSize]
        window.contentViewController = content
        window.setContentSize(NSSize(width: 780, height: 560))
        if !window.setFrameUsingName("VerbNotepad") { window.center() }
        window.setFrameAutosaveName("VerbNotepad")
        window.keep(within: Self.notepadLimits)
        notesDelegate.limits = Self.notepadLimits
        // A main window in the Dock keeps Verb in the Dock too.
        notesDelegate.closed = { [weak self] in if self?.window?.isVisible != true && self?.window?.isMiniaturized != true { NSApp.setActivationPolicy(.accessory) } }
        window.delegate = notesDelegate
        return window
    }

    @objc func showMainWindow() { NSApp.setActivationPolicy(.regular); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    @objc func openSettings() { show(.settings) }
    func titleWindow(_ page: Page? = nil) {
        guard let model else { return }
        window?.title = "Verb · " + (page ?? model.page).title(model.lang)
    }
    @objc func goToPage(_ sender: NSMenuItem) { if Page.allCases.indices.contains(sender.tag) { show(Page.allCases[sender.tag]) } }
    /// A page asked for from a menu: it sets the welcome aside, to carry on at the next launch,
    /// and ends a tour.
    func show(_ page: Page) {
        guard let model else { return }
        if model.welcome != nil { model.welcome = nil }
        if model.tourStop != nil { model.endTour() }
        model.page = page; showMainWindow()
    }
    @objc func takeTour() { model?.startTour() }
    @objc func reportProblem() { model?.settingsTab = .general; show(.settings); model?.reporting = true }
    @objc func showWelcome() { model?.startWelcome() }
    @objc func about() {
        let t = model?.lang ?? Lang(language: .english)
        let serif = NSFont.systemFont(ofSize: 13).fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0.withSymbolicTraits(.italic), size: 13) } ?? .systemFont(ofSize: 13)
        let credits = NSMutableAttributedString(string: "Verba volant, scripta manent.\n", attributes: [.font: serif, .foregroundColor: NSColor.labelColor])
        credits.append(NSAttributedString(string: t("Personal dictation for macOS, local first.", "Dettatura personale per macOS, prima di tutto in locale.") + "\nMLX Audio Swift · Parakeet · Qwen ASR · Ollama",
                                          attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "Verb", .applicationVersion: AppInfo.version, .version: "", .credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }
    /// A size given from outside a drag, as by tiling, AppleScript or a saved frame, comes back
    /// within the limits too: a drag alone keeps to them by itself.
    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === self.window else { return }
        window.keep(within: Self.mainLimits)
        measureWindowButtons()
    }

    /// Where macOS draws close, minimise and zoom in the main window, from its top left corner.
    func measureWindowButtons() {
        guard let window, let model, let close = window.standardWindowButton(.closeButton), let zoom = window.standardWindowButton(.zoomButton) else { return }
        let first = close.convert(close.bounds, to: nil), last = zoom.convert(zoom.bounds, to: nil)
        let frame = CGRect(x: first.minX, y: window.frame.height - max(first.maxY, last.maxY), width: last.maxX - first.minX, height: max(first.height, last.height))
        guard frame.width > 0, model.windowButtons.frame != frame else { return }
        model.windowButtons = WindowButtons(frame: frame)
    }

    @objc func toggleSidebar(_ sender: Any?) { model?.settings.sidebarCollapsed.toggle() }
    func windowWillClose(_ notification: Notification) {
        // The Dock icon stays while the notepad is still open or waiting in the Dock.
        if notesWindow?.isVisible != true && notesWindow?.isMiniaturized != true { NSApp.setActivationPolicy(.accessory) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showMainWindow(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    /// Quitting mid-way stops work under way: a meeting, a dictation or a download asks first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, let reason = model.quitWouldInterrupt(model.lang) else { return .terminateNow }
        let t = model.lang
        let alert = NSAlert()
        alert.messageText = reason.title; alert.informativeText = reason.detail
        alert.addButton(withTitle: reason.keep)
        alert.addButton(withTitle: t("Quit", "Esci"))
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) { model?.shutdown() }
}

extension View {
    /// A window's smallest and largest sizes, for its hosting controller to hand to the window.
    func frame(limits: WindowLayout.Limits) -> some View {
        frame(minWidth: limits.min.width, maxWidth: limits.max.width, minHeight: limits.min.height, maxHeight: limits.max.height)
    }
}

extension NSWindow {
    /// Its size brought within the limits it has room for on its screen. The limits themselves
    /// are the view's: SwiftUI hands them to the window, and a drag keeps to them.
    func keep(within wanted: WindowLayout.Limits) {
        guard let screen = screen ?? NSScreen.main else { return }
        let limits = WindowLayout.limits(wanted, room: contentRect(forFrameRect: screen.visibleFrame).size)
        let size = contentRect(forFrameRect: frame).size
        let fitted = WindowLayout.fit(size, in: limits)
        if fitted != size { setContentSize(fitted) }
    }
}

extension AppDelegate: NSMenuItemValidation {
    /// The sidebar's command says what it will do.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(toggleSidebar(_:)), let model else { return true }
        let t = model.lang
        item.title = model.settings.sidebarCollapsed ? t("Show Whole Sidebar", "Mostra tutta la barra laterale") : t("Show Only Icons in Sidebar", "Mostra solo le icone nella barra laterale")
        return model.welcome == nil
    }
}

/// Tells Verb when the notepad closes, to put Verb back in the menu bar alone.
final class NotesWindowDelegate: NSObject, NSWindowDelegate {
    var closed: () -> Void = {}
    var limits: WindowLayout.Limits?
    @MainActor func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let limits else { return }
        window.keep(within: limits)
    }
    func windowWillClose(_ notification: Notification) { closed() }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    // Verb lives in the menu bar; the Dock icon appears only while the window is open.
    application.setActivationPolicy(.accessory)
    application.run()
}
