import AppKit
import LimitsTrayCore
import ServiceManagement
import UserNotifications

final class StatusHoverView: NSView {
    var onHoverEnter: (() -> Void)?
    var onHoverExit: (() -> Void)?
    var onRightClick: (() -> Void)?

    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverEnter?()
    }

    override func mouseExited(with event: NSEvent) {
        onHoverExit?()
    }

    override func rightMouseUp(with event: NSEvent) {
        onRightClick?()
    }

    override func mouseUp(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            onRightClick?()
        } else {
            super.mouseUp(with: event)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private var popoverPanel: NSPanel!
    private var popoverView: PopoverView!
    private var menu: NSMenu!
    private var settingsMenu: NSMenu!
    private var startupItem: NSMenuItem!
    private var resetNewsItem: NSMenuItem!
    private var showForecastItem: NSMenuItem!
    private var hideEmptyItem: NSMenuItem!
    private var fixedSettingsCount = 0
    private var themeItems: [String: NSMenuItem] = [:]

    private let options = Settings.load()
    private let history = BurnStore.load()
    private let newsClient = ResetNewsClient()
    private let coordinator = RefreshCoordinator()

    private var pollTimer: Timer?
    private var newsTimer: Timer?
    private var hideTimer: Timer?
    private var isRefreshing = false
    private var deliverToVisible = false
    private var isFetchingNews = false
    private var isMenuOpen = false
    private var newsTask: Task<Void, Never>?
    private var outsideCount = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupPanel()
        setupMenu()
        setupStatusItem()
        setupNotifications()

        if let cached = Sources.loadCache() {
            popoverView.anti = cached.withSource(.cache)
            popoverView.offline = true
        }
        popoverView.updateLayout()
        updateIcon()

        pollTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.refreshQuotas()
        }
        newsTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.checkResetNews()
        }

        refreshQuotas()
        if options.resetNews {
            checkResetNews()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        newsTimer?.invalidate()
        hideTimer?.invalidate()
        newsTask?.cancel()
    }

    private func setupPanel() {
        popoverView = PopoverView(options: options)
        popoverView.history = history
        popoverView.onOpenSource = {
            NSWorkspace.shared.open(ResetNews.siteURL)
        }

        popoverPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: PopoverView.panelWidth, height: 154),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        popoverPanel.isFloatingPanel = true
        popoverPanel.level = .statusBar
        popoverPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        popoverPanel.backgroundColor = .clear
        popoverPanel.isOpaque = false
        popoverPanel.hasShadow = true
        popoverPanel.contentView = popoverView
        popoverPanel.hidesOnDeactivate = false
    }

    private func setupMenu() {
        menu = NSMenu()
        menu.delegate = self

        let settingsParent = NSMenuItem(title: "Настройки", action: nil, keyEquivalent: "")
        settingsMenu = NSMenu()
        settingsMenu.delegate = self
        settingsParent.submenu = settingsMenu

        startupItem = NSMenuItem(title: "Запускать вместе с macOS", action: #selector(toggleStartup), keyEquivalent: "")
        startupItem.target = self
        settingsMenu.addItem(startupItem)

        resetNewsItem = NSMenuItem(
            title: "Сбросы Codex и уведомления (codex-reset.com)",
            action: #selector(toggleResetNews),
            keyEquivalent: ""
        )
        resetNewsItem.target = self
        resetNewsItem.state = options.resetNews ? .on : .off
        settingsMenu.addItem(resetNewsItem)

        showForecastItem = NSMenuItem(
            title: "Прогноз расхода квот",
            action: #selector(toggleShowForecast),
            keyEquivalent: ""
        )
        showForecastItem.target = self
        showForecastItem.state = options.showForecast ? .on : .off
        settingsMenu.addItem(showForecastItem)

        let clearHistoryItem = NSMenuItem(
            title: "Очистить историю расхода",
            action: #selector(clearBurnHistory),
            keyEquivalent: ""
        )
        clearHistoryItem.target = self
        settingsMenu.addItem(clearHistoryItem)

        hideEmptyItem = NSMenuItem(
            title: "Скрывать модели без данных",
            action: #selector(toggleHideEmpty),
            keyEquivalent: ""
        )
        hideEmptyItem.target = self
        hideEmptyItem.state = options.hideEmpty ? .on : .off
        settingsMenu.addItem(hideEmptyItem)

        let themeParent = NSMenuItem(title: "Тема", action: nil, keyEquivalent: "")
        let themeSubmenu = NSMenu()
        for (label, value) in [("Тёмная", "dark"), ("Светлая", "light")] {
            let item = NSMenuItem(title: label, action: #selector(selectTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = (options.theme != "light") == (value == "dark") ? .on : .off
            themeItems[value] = item
            themeSubmenu.addItem(item)
        }
        themeParent.submenu = themeSubmenu
        settingsMenu.addItem(themeParent)

        settingsMenu.addItem(NSMenuItem.separator())
        let header = NSMenuItem(title: "Лимиты Antigravity", action: nil, keyEquivalent: "")
        header.isEnabled = false
        settingsMenu.addItem(header)
        fixedSettingsCount = settingsMenu.numberOfItems

        menu.addItem(settingsParent)
        menu.addItem(NSMenuItem(title: "Выход", action: #selector(quitApp), keyEquivalent: "q"))
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.image = StatusIcon.render(codex: nil)
        button.imagePosition = .imageOnly
        button.toolTip = nil
        button.target = self
        button.action = #selector(statusButtonClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let hoverView = StatusHoverView(frame: button.bounds)
        hoverView.autoresizingMask = [.width, .height]
        hoverView.onHoverEnter = { [weak self] in
            self?.showPopover()
        }
        hoverView.onRightClick = { [weak self] in
            self?.openContextMenu()
        }
        button.addSubview(hoverView)
    }

    private func setupNotifications() {
        UNUserNotificationCenter.current().delegate = self
    }

    @objc private func statusButtonClicked(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            openContextMenu()
        } else if popoverPanel.isVisible {
            hidePopover()
        } else {
            showPopover()
        }
    }

    private func openContextMenu() {
        hidePopover()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu == self.menu {
            isMenuOpen = true
            hidePopover()
        } else if menu == settingsMenu {
            updateStartupMenuItem()
            rebuildModelMenuItems()
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu == self.menu {
            isMenuOpen = false
        }
    }

    private func updateStartupMenuItem() {
        let enabled = SMAppService.mainApp.status == .enabled
        startupItem.state = enabled ? .on : .off
        startupItem.isEnabled = true
    }

    private func rebuildModelMenuItems() {
        for (value, item) in themeItems {
            item.state = (options.theme != "light") == (value == "dark") ? .on : .off
        }
        while settingsMenu.numberOfItems > fixedSettingsCount {
            settingsMenu.removeItem(at: fixedSettingsCount)
        }
        for row in popoverView.anti?.rows ?? [] {
            let item = NSMenuItem(title: row.name, action: #selector(toggleModel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = row.name
            item.state = options.hidden.contains(row.name) ? .off : .on
            settingsMenu.addItem(item)
        }
    }

    @objc private func toggleStartup() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "LimitsTray"
            alert.informativeText = "macOS не разрешила изменить автозапуск."
            alert.runModal()
        }
        updateStartupMenuItem()
    }

    @objc private func toggleResetNews() {
        options.resetNews.toggle()
        options.save()
        resetNewsItem.state = options.resetNews ? .on : .off
        if options.resetNews {
            requestNotificationPermission()
            checkResetNews()
        } else {
            newsTask?.cancel()
            newsTask = nil
            isFetchingNews = false
        }
        popoverView.updateLayout()
        if popoverPanel.isVisible { positionPopover() }
    }

    @objc private func toggleHideEmpty() {
        options.hideEmpty.toggle()
        options.save()
        hideEmptyItem.state = options.hideEmpty ? .on : .off
        popoverView.updateLayout()
        if popoverPanel.isVisible { positionPopover() }
    }

    @objc private func toggleShowForecast() {
        options.showForecast.toggle()
        options.save()
        showForecastItem.state = options.showForecast ? .on : .off
        popoverView.updateLayout()
        if popoverPanel.isVisible { positionPopover() }
    }

    @objc private func clearBurnHistory() {
        history.clear()
        popoverView.updateLayout()
        if popoverPanel.isVisible { positionPopover() }
    }

    @objc private func selectTheme(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        options.theme = value
        options.save()
        for (key, item) in themeItems {
            item.state = key == value ? .on : .off
        }
        popoverView.needsDisplay = true
    }

    @objc private func toggleModel(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        if options.hidden.contains(name) {
            options.hidden.remove(name)
            sender.state = .on
        } else {
            options.hidden.insert(name)
            sender.state = .off
        }
        options.save()
        popoverView.updateLayout()
        if popoverPanel.isVisible { positionPopover() }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func showPopover() {
        guard !isMenuOpen else { return }
        if !popoverPanel.isVisible {
            popoverView.updateLayout()
            positionPopover()
            popoverPanel.orderFrontRegardless()
            startHideMonitor()
            refreshQuotas(fromHover: true)
        }
    }

    private func hidePopover() {
        hideTimer?.invalidate()
        hideTimer = nil
        outsideCount = 0
        popoverPanel.orderOut(nil)
    }

    private func positionPopover() {
        guard let button = statusItem.button, let window = button.window else { return }
        let buttonRectInScreen = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screenFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: PopoverView.panelWidth, height: popoverView.preferredHeight())
        let gap: CGFloat = 6

        var originX = buttonRectInScreen.midX - size.width / 2
        originX = max(screenFrame.minX + 6, min(originX, screenFrame.maxX - size.width - 6))
        var originY = buttonRectInScreen.minY - size.height - gap
        if originY < screenFrame.minY + 6 {
            originY = buttonRectInScreen.maxY + gap
        }

        popoverPanel.setFrame(NSRect(x: originX, y: originY, width: size.width, height: size.height), display: true)
    }

    private func startHideMonitor() {
        hideTimer?.invalidate()
        outsideCount = 0
        hideTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, self.popoverPanel.isVisible else { return }
            let mouse = NSEvent.mouseLocation
            let insidePanel = self.popoverPanel.frame.insetBy(dx: -4, dy: -4).contains(mouse)
            var insideIcon = false
            if let button = self.statusItem.button, let window = button.window {
                let rect = window.convertToScreen(button.convert(button.bounds, to: nil)).insetBy(dx: -6, dy: -6)
                insideIcon = rect.contains(mouse)
            }
            if insideIcon || insidePanel {
                self.outsideCount = 0
            } else {
                self.outsideCount += 1
                if self.outsideCount >= 4 {
                    self.hidePopover()
                }
            }
        }
    }

    private func refreshQuotas(fromHover: Bool = false) {
        if isRefreshing {
            if fromHover {
                deliverToVisible = true
            }
            return
        }
        isRefreshing = true
        let hadCodex = popoverView.codex != nil
        let now = Date()
        let tryLive = coordinator.shouldAttemptLive(now: now, fromHover: fromHover)
        if tryLive {
            coordinator.markLiveAttempt(now: now)
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            var liveResult: CodexReadResult?
            var fallbackCodex: Snapshot?

            if tryLive {
                let live = CodexLive.read()
                liveResult = live
                self?.coordinator.recordLiveResult(live.status, now: Date())
                if (live.status != .ok || live.snapshot == nil) && !hadCodex {
                    fallbackCodex = Sources.codex()?.withSource(.fallbackLogs)
                }
            } else if !hadCodex {
                fallbackCodex = Sources.codex()?.withSource(.fallbackLogs)
            }

            let nextAnti = Sources.antigravity()

            DispatchQueue.main.async {
                guard let self = self else { return }
                if let live = liveResult {
                    if live.status == .ok, let liveSnapshot = live.snapshot {
                        self.popoverView.codex = liveSnapshot
                        self.popoverView.codexLiveFailed = false
                        self.popoverView.codexAuthBlocked = false
                        self.history.recordSnapshot(source: "codex", snapshot: liveSnapshot)
                    } else {
                        self.popoverView.codexLiveFailed = true
                        self.popoverView.codexAuthBlocked = (live.status == .authOrPolicyError)
                        if self.popoverView.codex == nil, let fallback = fallbackCodex {
                            self.popoverView.codex = fallback
                        }
                    }
                } else if self.popoverView.codex == nil, let fallback = fallbackCodex {
                    self.popoverView.codex = fallback
                }

                if let nextAnti = nextAnti {
                    self.popoverView.anti = nextAnti
                    self.popoverView.offline = false
                    self.history.recordSnapshot(source: "antigravity", snapshot: nextAnti)
                    Sources.saveCache(nextAnti)
                } else {
                    self.popoverView.offline = true
                    if self.popoverView.anti == nil, let cached = Sources.loadCache() {
                        self.popoverView.anti = cached.withSource(.cache)
                    }
                }

                self.history.save()
                self.popoverView.loading = false
                self.popoverView.updateLayout()
                if self.popoverPanel.isVisible || self.deliverToVisible {
                    self.deliverToVisible = false
                    self.positionPopover()
                }
                self.updateIcon()
                self.isRefreshing = false
            }
        }
    }

    private func updateIcon() {
        statusItem.button?.image = StatusIcon.render(codex: popoverView.codex, stale: popoverView.codexLiveFailed)
    }

    private func checkResetNews() {
        guard options.resetNews, !isFetchingNews, Date() >= newsClient.nextCheck else { return }
        isFetchingNews = true
        let previous = popoverView.news
        newsTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let next = try await self.newsClient.fetch()
                if Task.isCancelled { return }
                let notice = next.notification(previous: previous, now: Date())
                await MainActor.run {
                    self.popoverView.news = next
                    self.popoverView.newsFailed = false
                    self.popoverView.updateLayout()
                    if self.popoverPanel.isVisible {
                        self.positionPopover()
                    }
                    if let notice = notice {
                        self.sendNotification(body: notice)
                    }
                    self.isFetchingNews = false
                }
            } catch {
                if Task.isCancelled { return }
                await MainActor.run {
                    self.popoverView.newsFailed = true
                    self.popoverView.updateLayout()
                    if self.popoverPanel.isVisible {
                        self.positionPopover()
                    }
                    self.isFetchingNews = false
                }
            }
        }
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendNotification(body: String) {
        let content = UNMutableNotificationContent()
        content.title = "Codex · codex-reset.com"
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        NSWorkspace.shared.open(ResetNews.siteURL)
        completionHandler()
    }
}
