import AppKit
import ApplicationServices
import AVFoundation
import UtsushieCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var statusMenu: NSMenu!
    private var config = UtsushieConfig()
    private var warnings = AppWarnings()
    private let hotkey = GlobalHotkey()
    private let libraryHotkey = GlobalHotkey(identifier: 2)
    private let overlay = OverlayController()
    private let capture = CaptureService()
    private let thumbnails = ThumbnailController()
    private var captureLibrary: CaptureLibraryController?
    private let updater = UpdaterFeature()
    var installedStatusMenu: NSMenu? { statusItem?.menu }
    var openDocumentationURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private let annotationNavigationDiagnostics = AnnotationNavigationDiagnostics()
    private let recordingBorder = RecordingBorder()
    private var recordingState = RecordingState()
    /// 停止の操作から、録画・スクロール撮影のストリームが止まり切るまで。この間もアップデートのアラートを出さない。
    private var stoppingStream = false
    /// 選択画面を閉じてから、画像の撮影で実画面を取得し終えるまで。この間もアップデートのアラートを出さない。
    private var capturingScreen = false
    private var activeRecording: RecordingService?
    /// スクロール撮影。録画と同じ`recordingState`・暗幕・メニューバーのバッジを使う。
    private var activeScroll: ScrollCaptureService?
    private var scrolling = false
    private var scrollProgress = ScrollCaptureService.Progress(height: 0, lost: false, reachedLimit: false)
    private var recordingStartTask: Task<Void, Never>?
    private var recordingToken: UUID?
    private var recordingTimer: Timer?
    private var recordingHostStart: Double = 0
    private var recordingDate = Date()
    private var recordingConfig = UtsushieConfig()
    private var stopWhenStarted = false
    private var quitAfterRecording = false
    private var borderRect: CGRect?
    private var shootItem: NSMenuItem!
    private var libraryItem: NSMenuItem!
    private var lastArea: LastArea?
    private var busy = false
    /// 選択画面を出す前に全画面を撮っている間。ホットキーの連打で二重に開かない。
    private var freezing = false
    private var warningItem: NSMenuItem!
    /// Finderの右クリックから渡されたファイル。起動の準備が終わるまで溜め、1回ずつ順に取り込む。
    private let finderImport = FinderImportService()
    private var launched = false
    private var pendingImports: [URL] = []
    private var importTask: Task<Void, Never>?
    private var configURL: URL { ConfigLoader.defaultPath() }
    private var lastURL: URL { ConfigLoader.directory().appendingPathComponent("last-area.json") }

    // バンドル済みのアイコンを共有し、状態の更新ごとに読み直さない。
    private static let logoIcon: NSImage? = {
        guard let url = Bundle.main.url(forResource: "utsushie", withExtension: "icns"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = false
        image.accessibilityDescription = "UTSUSHIE 待機中"
        return image
    }()

    /// 起動していないときの右クリックでも受け取れるよう、起動直後の依頼より先に受け手を置く。
    func applicationWillFinishLaunching(_ notification: Notification) {
        finderImport.onFiles = { [weak self] in self?.importFiles($0) }
        NSApp.servicesProvider = finderImport
    }
    /// 「このアプリケーションで開く」から渡されたファイル。
    func application(_ application: NSApplication, open urls: [URL]) { importFiles(urls) }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        annotationNavigationDiagnostics.start()
        lastArea = LastArea.load(from: lastURL)
        installStatusMenu()
        thumbnails.onArtifactsChange = { [weak self] in self?.captureLibrary?.refresh() }
        thumbnails.onLibraryExportStatus = { [weak self] url, status in self?.captureLibrary?.setExportStatus(url, status: status) }
        thumbnails.onWarning = { [weak self] in self?.addWarning($0) }
        thumbnails.onPinFailure = { [weak self] in self?.alert("画像をピン留めできませんでした", $0.localizedDescription) }
        thumbnails.pins.onAdded = { [weak self] in self?.capture.prefetch() }
        reloadConfig()
        VideoEditStore.cleanupAtLaunch(directory: config.outputURL()).forEach { addWarning($0) }
        updateWarnings()
        hotkey.onPress = { [weak self] in self?.shoot() }
        libraryHotkey.onPress = { [weak self] in self?.openLibrary() }
        overlay.onCapture = { [weak self] request, remember, output in
            guard let self else { return }
            switch output {
            case .video: self.startRecording(request, remember: remember)
            case .scroll: self.startScroll(request.rect, remember: remember)
            case .image: self.take(request, remember: remember)
            }
        }
        overlay.onMoveLast = { [weak self] rect in self?.persistLast(rect) }
        overlay.onCancel = { [weak self] in
            self?.recordingStartTask?.cancel()
            self?.thumbnails.setSuspended(false)
            self?.capture.prefetch()
        }
        thumbnails.onCardAdded = { [weak self] in self?.capture.prefetch() }
        capture.prefetch()
        overlay.onAccessibilityNeeded = { [weak self] in self?.openPrivacy("Privacy_Accessibility") }
        // AppKitが初期化中の例外を捕捉しても、メニューと撮影の準備は完了した状態にする。
        captureLibrary = CaptureLibraryController(directory: { [weak self] in self?.config.outputURL() ?? UtsushieConfig().outputURL() },
            config: { [weak self] in self?.config ?? UtsushieConfig() }, thumbnails: thumbnails)
        NSUpdateDynamicServices()
        launched = true
        if !pendingImports.isEmpty { let urls = pendingImports; pendingImports = []; importFiles(urls) }
    }
    /// 撮影と同じく保存フォルダへ写してカードを出し、最初の1件だけ編集画面を開く。元のファイルは変えない。
    func importFiles(_ urls: [URL]) {
        importLog.debug("import requested: files=\(urls.count, privacy: .public) launched=\(self.launched, privacy: .public)")
        guard launched else { pendingImports += urls; return }
        let previous = importTask
        // 前の取り込みを待つ間も、写す前のファイルがあるので数える。
        let work = thumbnails.backgroundWork
        work.begin(.importFiles)
        importTask = Task {
            defer { work.end(.importFiles) }
            await previous?.value
            await runImport(urls)
        }
    }
    private func runImport(_ urls: [URL]) async {
        reloadConfig()
        let snapshot = config
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
        var cardIDs: [UUID] = []
        var failures: [(name: String, reason: String)] = []
        // 取り込みと知らせの間はカードを隠して寿命を止める。撮影の操作で選択画面を開閉しても、この間は戻さない。
        thumbnails.setHoldingForImport(true)
        for url in urls {
            guard let media = CaptureImporter.media(of: url) else {
                failures.append((url.lastPathComponent, "画像か動画ではありません")); continue
            }
            do {
                let action = CaptureImport.action(for: url, media: media, outputDirectory: snapshot.outputURL())
                if action == .editInPlace {
                    cardIDs.append(try await thumbnails.restore(url, seconds: snapshot.thumbnailSeconds, screen: screen))
                    continue
                }
                let imported = try await CaptureImporter.importFile(url, media: media, action: action, config: snapshot)
                if imported.usedDefaultName { addWarning(CaptureFileNaming.fallbackWarning) }
                // 元の画像はFinderにあるので、取り込んだだけではクリップボードを変えない。保存したときに撮影と同じく載せる。
                cardIDs.append(thumbnails.add(imported.artifact, image: imported.image, copied: false,
                    seconds: snapshot.thumbnailSeconds, screen: screen))
            } catch {
                importLog.notice("import failed: \(error.localizedDescription, privacy: .public)")
                failures.append((url.lastPathComponent, error.localizedDescription))
            }
        }
        importLog.debug("import finished: cards=\(cardIDs.count, privacy: .public) failures=\(failures.count, privacy: .public)")
        // 知らせを読んで閉じてから編集画面を開き、モーダルの下に隠さない。
        if !failures.isEmpty {
            alert(cardIDs.isEmpty ? "取り込めませんでした" : "一部のファイルを取り込めませんでした", CaptureImport.failureMessage(failures))
        }
        // 全部をカードにしてから開く。キーの受け手を開くカードにするので、続けて出すカードは編集画面のキーを取らない。
        if let first = cardIDs.first { thumbnails.edit(first) }
        // 撮影・録画で隠している間は、そちらが解けたときに戻る。
        thumbnails.setHoldingForImport(false)
    }
    /// 設定や保存先を読まず、一覧の生成より先に完全なメニューを取り付ける。
    func installStatusMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.imageScaling = .scaleProportionallyDown
        statusItem.button?.image = Self.logoIcon ?? NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "UTSUSHIE")
        let menu = NSMenu(); menu.delegate = self; menu.autoenablesItems = false
        func add(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: key); item.target = self; menu.addItem(item)
            return item
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "開発版"
        let versionItem = NSMenuItem(title: "UTSUSHIE \(version)", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false; menu.addItem(versionItem)
        _ = add("アップデートを確認…", #selector(checkForUpdates))
        _ = add("ドキュメントを開く", #selector(openDocumentation))
        menu.addItem(.separator())
        shootItem = add("撮影", #selector(shoot))
        menu.addItem(.separator())
        libraryItem = add(CaptureLibraryController.openMenuTitle, #selector(openLibrary))
        _ = add("保存フォルダを開く", #selector(openFolder))
        _ = add("設定ファイルを開く", #selector(openConfig))
        warningItem = add("", #selector(showWarnings))
        warningItem.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "設定の警告")
        menu.addItem(.separator())
        _ = add("UTSUSHIEを終了", #selector(quitApp), key: "q")
        updater.workState = { [unowned self] in updateWorkState }
        updater.quit = { [unowned self] in quitApp() }
        statusMenu = menu
        statusItem.menu = menu
        statusItem.button?.target = self; statusItem.button?.action = #selector(statusClicked)
    }
    func applicationWillTerminate(_ notification: Notification) {
        annotationNavigationDiagnostics.stop()
        hotkey.stop(); libraryHotkey.stop(); captureLibrary?.close()
        overlay.close(); recordingBorder.close(); recordingTimer?.invalidate()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }; statusItem = nil
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        if recordingState.phase == .idle { reloadConfig() }
        shootItem.isEnabled = recordingState.phase == .recording || !busy && recordingState.phase == .idle
    }
    private func reloadConfig() {
        let result = ConfigLoader.load()
        config = result.config
        var configWarnings = result.warnings
        thumbnails.corner = config.thumbnailCorner
        // 設定変更で撮影と一覧のキーを交換しても、古い一覧の登録を先に解放する。
        libraryHotkey.unregister()
        if let warning = hotkey.register(config.hotkey) { configWarnings.append(warning) }
        if let key = config.libraryHotkey {
            if let warning = libraryHotkey.register(key) { configWarnings.append(CaptureLibraryController.displayName + ": " + warning) }
        } else { libraryHotkey.unregister() }
        libraryItem?.title = CaptureLibraryController.openMenuTitle + (config.libraryHotkey.map { "  " + HotkeyPresentation.label($0) } ?? "")
        updateHotkeyLabel()
        replaceConfigurationWarnings(configWarnings)
    }
    /// 設定由来の警告だけを差し替え、保存時などに足した警告は残す。
    func replaceConfigurationWarnings(_ configWarnings: [String]) {
        warnings.replaceConfiguration(configWarnings)
        updateWarnings()
    }
    private func updateHotkeyLabel() {
        // 表示だけを設定から作る。グローバルホットキーの物理キー判定は登録側へ任せる。
        let title = recordingState.phase == .recording ? "録画を停止" : "撮影"
        shootItem.title = title
        let label = HotkeyPresentation.label(config.hotkey)
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: 244)]
        let attributed = NSMutableAttributedString(string: title + "\t" + label,
            attributes: [.font: NSFont.menuFont(ofSize: 0), .paragraphStyle: style])
        attributed.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor,
                                range: NSRange(location: (title as NSString).length + 1, length: (label as NSString).length))
        shootItem.attributedTitle = attributed
    }
    private func updateWarnings() {
        warningItem?.isHidden = warnings.menuTitle == nil
        warningItem?.title = warnings.menuTitle ?? ""
    }
    /// 保存時に見つかった問題を設定の警告と同じメニューへ出す。設定を読み直しても終了まで残す。
    func addWarning(_ warning: String) {
        warnings.add(warning); updateWarnings()
    }
    var warningMessages: [String] { warnings.all }
    @objc private func showWarnings() { alert("UTSUSHIEの警告", warnings.all.joined(separator: "\n")) }
    @objc private func openLibrary() {
        reloadConfig()
        guard let captureLibrary else {
            alert("\(CaptureLibraryController.displayName)を開けませんでした", "アプリを再起動してください。")
            return
        }
        captureLibrary.open()
    }
    @objc private func shoot() {
        if recordingState.phase == .recording { stopRecording(); return }
        guard !busy, !freezing else { return }
        if overlay.isVisible { overlay.repeatCapture(); return }
        reloadConfig()
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            alert("画面収録の許可が必要です", "システム設定の「プライバシーとセキュリティ → 画面収録」でUTSUSHIEを許可してください。許可後にアプリを再起動してください。")
            openPrivacy("Privacy_ScreenCapture")
            return
        }
        let last = lastArea.flatMap { CaptureGeometry.isVisible($0.rect, displays: ScreenGeometry.displays) ? $0.rect : nil }
        thumbnails.setSuspended(true)
        overlay.config = config
        freezing = true
        let start = ContinuousClock.now
        Task {
            // 撮れなければ止めずに今の画面で選ばせる。
            let frozen = try? await capture.freeze(excluding: CaptureWindowExclusion.windows())
            freezing = false
            overlay.show(last: last, frozen: frozen)
            CaptureService.log.debug("overlay shown: elapsed=\(start.duration(to: .now), privacy: .public)")
        }
    }
    private func startRecording(_ request: CaptureRequest, remember: Bool) {
        guard !busy else { return }
        guard VideoGeometry.display(containing: request.rect, displays: ScreenGeometry.displays) != nil else {
            overlay.showError(CaptureError.unavailable("動画は1つのディスプレイの中で選んでください")); return
        }
        guard recordingState.begin() else { return }
        busy = true; stopWhenStarted = false
        let token = UUID(); recordingToken = token
        recordingConfig = config; recordingDate = Date()
        recordingConfig.video = overlay.state.effectiveVideoConfig(config.video)
        let audio = overlay.state.audio
        updateRecordingStatus()
        recordingStartTask = Task {
            var prepared: RecordingService?
            do {
                if audio.capturesMicrophone { try await requestMicrophone() }
                // 録画中の暗幕も開始前にウィンドウ番号を確保し、撮影用UIだけを除外する。描くのは選択画面を閉じるときから。
                borderRect = request.rect; recordingBorder.show(rect: request.rect)
                let excluded = CaptureWindowExclusion.windows()
                // 準備中のEscはTaskを取消し、非同期処理の後から録画が始まることを防ぐ。
                let session = try await RecordingService.prepare(request: request, config: recordingConfig.video, audio: audio,
                    directory: recordingConfig.outputURL(), excluding: excluded, onStop: { [weak self] in
                        // 古いSCStreamの遅延通知で次の録画を止めない。
                        guard let self, self.recordingToken == token else { return }
                        self.streamStopped()
                    })
                prepared = session
                try Task.checkCancellation()
                activeRecording = session
                // 暗幕を消さずに選択画面から引き継ぐ。
                recordingBorder.reveal()
                overlay.close()
                recordingHostStart = ProcessInfo.processInfo.systemUptime
                try await session.start()
                recordingState.didStart()
                if remember { persistLast(request.rect) }
                thumbnails.beforeShowingCard = { [weak self, weak session] window in
                    guard let self, let session else { return true }
                    guard self.recordingState.phase == .recording else { return false }
                    do { try await session.excludeBeforeShowing(window); return true }
                    catch { self.stopRecording(); return false }
                }
                thumbnails.setSuspended(false)
                updateRecordingStatus()
                recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.recordingTick() }
                }
                recordingStartTask = nil
                if stopWhenStarted || quitAfterRecording { stopRecording() }
            } catch {
                await prepared?.abort()
                activeRecording = nil; recordingToken = nil; recordingState.reset(); busy = false
                recordingBorder.close(); borderRect = nil; thumbnails.setSuspended(false)
                recordingStartTask = nil; updateRecordingStatus()
                if !(error is CancellationError) {
                    if overlay.isVisible { overlay.showError(error) }
                    else { alert("録画を開始できませんでした", error.localizedDescription) }
                }
                if quitAfterRecording { NSApp.terminate(nil) }
            }
        }
    }
    /// 範囲はウィンドウ・要素で選んでも、決めた時点の枠に固定する。ウィンドウが動いても追わない。
    private func startScroll(_ rect: CGRect, remember: Bool) {
        guard !busy else { return }
        guard VideoGeometry.display(containing: rect, displays: ScreenGeometry.displays) != nil else {
            overlay.showError(CaptureError.unavailable("スクロール撮影は1つのディスプレイの中で選んでください")); return
        }
        guard recordingState.begin() else { return }
        busy = true; stopWhenStarted = false; scrolling = true
        let token = UUID(); recordingToken = token
        recordingConfig = config; recordingDate = Date()
        let downscale = overlay.state.effectiveDownscale(config: config)
        scrollProgress = .init(height: 0, lost: false, reachedLimit: false)
        updateRecordingStatus()
        recordingStartTask = Task {
            var prepared: ScrollCaptureService?
            do {
                borderRect = rect; recordingBorder.show(rect: rect, video: false)
                let excluded = CaptureWindowExclusion.windows()
                let session = try await ScrollCaptureService.prepare(rect: rect, downscale: downscale, excluding: excluded,
                    onProgress: { [weak self] progress in
                        guard let self, self.recordingToken == token else { return }
                        self.scrollProgressed(progress)
                    }, onStop: { [weak self] in
                        guard let self, self.recordingToken == token else { return }
                        self.streamStopped()
                    })
                prepared = session
                try Task.checkCancellation()
                activeScroll = session
                recordingBorder.reveal()
                overlay.close()
                try await session.start()
                recordingState.didStart()
                if remember { persistLast(rect) }
                // 撮っている範囲へカードを写さないよう、止めるまでカードを隠したままにする。
                updateRecordingStatus()
                recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.recordingTick() }
                }
                recordingStartTask = nil
                if stopWhenStarted || quitAfterRecording { stopRecording() }
            } catch {
                await prepared?.stop()
                activeScroll = nil; scrolling = false; recordingToken = nil; recordingState.reset(); busy = false
                recordingBorder.close(); borderRect = nil; thumbnails.setSuspended(false)
                recordingStartTask = nil; updateRecordingStatus()
                if !(error is CancellationError) {
                    if overlay.isVisible { overlay.showError(error) }
                    else { alert("スクロール撮影を開始できませんでした", error.localizedDescription) }
                }
                if quitAfterRecording { NSApp.terminate(nil) }
            }
        }
    }
    private func scrollProgressed(_ progress: ScrollCaptureService.Progress) {
        scrollProgress = progress
        updateRecordingStatus()
        if progress.reachedLimit { stopRecording() }
    }
    private func stopScroll() {
        guard let session = activeScroll, recordingState.stop() else { return }
        recordingTimer?.invalidate(); recordingTimer = nil
        recordingBorder.close(); borderRect = nil; updateRecordingStatus()
        let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == session.displayID }
        let snapshot = recordingConfig
        stoppingStream = true
        Task {
            await session.stop()
            stoppingStream = false
            if let result = await session.finish() {
                do {
                    let image = result.image
                    let (data, saved) = try await Task.detached(priority: .userInitiated) {
                        let data = try WebPEncoder.encode(image, quality: snapshot.quality, lossless: snapshot.lossless)
                        let saved = try ArtifactStore.save(data: data, kind: .webP, directory: snapshot.outputURL(), pattern: snapshot.fileName)
                        return (data, saved)
                    }.value
                    if saved.usedDefaultName { addWarning(CaptureFileNaming.fallbackWarning) }
                    let artifact = SharedArtifact(url: saved.url, kind: .webP, width: image.width, height: image.height,
                        byteCount: data.count, pixelScale: session.pixelScale)
                    let copied = snapshot.clipboard.copiesAutomatically && ClipboardWriter.copy(artifact, data: data, mode: snapshot.clipboard)
                    thumbnails.setSuspended(false)
                    thumbnails.add(artifact, image: image, copied: copied, seconds: snapshot.thumbnailSeconds, screen: screen,
                        notice: result.reachedLimit ? ScrollPresentation.limitNotice : nil)
                } catch {
                    thumbnails.setSuspended(false)
                    alert("撮影できませんでした", error.localizedDescription)
                }
            } else { thumbnails.setSuspended(false) }
            activeScroll = nil; scrolling = false; recordingToken = nil; recordingState.reset(); busy = false; updateRecordingStatus()
            if quitAfterRecording { NSApp.terminate(nil) }
        }
    }
    private func requestMicrophone() async throws {
        let denied = CaptureError.unavailable("マイクの許可が必要です。システム設定の「プライバシーとセキュリティ → マイク」でUTSUSHIEを許可してください")
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return
        case .notDetermined:
            // 許可の確認を選択画面の下に隠さない。範囲は決まっているので閉じてから尋ねる。
            overlay.close()
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw denied }
            try Task.checkCancellation()
        default:
            openPrivacy("Privacy_Microphone")
            throw denied
        }
    }
    private func streamStopped() {
        if recordingState.phase == .starting { stopWhenStarted = true }
        else { stopRecording() }
    }
    private func recordingTick() {
        if let scroll = activeScroll {
            guard recordingState.phase == .recording else { return }
            if !ScreenGeometry.displays.contains(where: { $0.id == scroll.displayID }) { stopRecording() }
            return
        }
        guard recordingState.phase == .recording, let session = activeRecording else { return }
        updateRecordingStatus()
        guard ScreenGeometry.displays.contains(where: { $0.id == session.displayID }) else { stopRecording(); return }
        if case let .window(id, _) = session.request {
            let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
            guard let bounds = info?.first?[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { stopRecording(); return }
            let rect = ScreenGeometry.appKit(cgRect)
            if rect != borderRect { borderRect = rect; recordingBorder.move(to: rect) }
        }
    }
    private func updateRecordingStatus() {
        let recording = recordingState.phase == .recording
        statusItem.menu = recording ? nil : statusMenu
        statusItem.length = recordingState.phase == .idle ? NSStatusItem.squareLength : NSStatusItem.variableLength
        let elapsed = ProcessInfo.processInfo.systemUptime - recordingHostStart
        var title = RecordingPresentation.title(phase: recordingState.phase, elapsed: elapsed)
        if scrolling {
            if recording { title = ScrollPresentation.status(height: scrollProgress.height) }
            let badge = scrollProgress.lost ? ScrollPresentation.lost : ScrollPresentation.badge(height: scrollProgress.height)
            recordingBorder.setBadge(recording ? badge : nil, alert: recording && scrollProgress.lost)
        } else {
            recordingBorder.setElapsed(recording ? MediaFormatting.elapsed(elapsed) : nil)
        }
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.title = ""
        if recording {
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white]
            let textSize = (title as NSString).size(withAttributes: attributes)
            button.image = NSImage(size: CGSize(width: ceil(textSize.width) + 12, height: 18), flipped: false) { rect in
                // スクロール撮影は画像なので、録画の赤ではなく藍の面にする。
                UIDrawing.fill(rect, color: self.scrolling ? UITheme.indigo : UITheme.redFace, radius: 5)
                (title as NSString).draw(at: CGPoint(x: 6, y: (18 - textSize.height) / 2), withAttributes: attributes)
                return true
            }
            button.image?.isTemplate = false
        } else if recordingState.phase == .idle {
            button.image = Self.logoIcon ?? NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "UTSUSHIE")
        } else {
            button.image = nil; button.title = title
        }
        button.setAccessibilityLabel(recording ? "録画を停止 \(title)" : "UTSUSHIE \(title)")
        updateHotkeyLabel()
        shootItem.isEnabled = recording || !busy && recordingState.phase == .idle
    }
    @objc private func statusClicked() {
        if RecordingPresentation.stopsOnClick(phase: recordingState.phase) { stopRecording() }
    }
    private func stopRecording() {
        if activeScroll != nil { stopScroll(); return }
        guard let session = activeRecording, recordingState.stop() else { return }
        let stoppedAt = ProcessInfo.processInfo.systemUptime
        let duration = max(0, stoppedAt - recordingHostStart)
        recordingTimer?.invalidate(); recordingTimer = nil
        thumbnails.setSuspended(true)
        recordingBorder.close(); borderRect = nil; updateRecordingStatus()
        let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == session.displayID }
        stoppingStream = true
        Task {
            // 停止中の最後のコマへ新しいカードが写らないよう、停止完了を先に待つ。
            await session.stop()
            stoppingStream = false
            thumbnails.beforeShowingCard = nil
            thumbnails.setSuspended(false)
            // finalizeが終わるまではファイルを共有させない。寿命も完了後から数える。
            let pending = SharedArtifact(url: recordingConfig.outputURL(), kind: .mp4, width: session.width,
                height: session.height, byteCount: 0, duration: duration)
            let cardID = thumbnails.add(pending, image: await session.firstFrame(), copied: false,
                seconds: recordingConfig.thumbnailSeconds, screen: screen, finalizing: true)
            var temporary: URL?
            do {
                let result = try await session.finish(hostTime: stoppedAt)
                temporary = result.temporaryURL
                let saved = try ArtifactStore.publishVideo(from: result.temporaryURL, date: recordingDate, pattern: recordingConfig.fileName)
                let url = saved.url
                temporary = nil
                if saved.usedDefaultName { addWarning(CaptureFileNaming.fallbackWarning) }
                let bytes = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
                let artifact = SharedArtifact(url: url, kind: .mp4, width: result.width, height: result.height,
                    byteCount: bytes, duration: result.duration, videoFPS: recordingConfig.video.fps,
                    videoCompression: recordingConfig.video.compression, pixelScale: session.pixelScale)
                let copied = recordingConfig.clipboard.copiesAutomatically && ClipboardWriter.copy(artifact, mode: recordingConfig.clipboard)
                thumbnails.complete(cardID, artifact: artifact, image: result.image, copied: copied)
            } catch {
                if let temporary { try? FileManager.default.removeItem(at: temporary) }
                thumbnails.remove(cardID)
                alert("録画を保存できませんでした", error.localizedDescription)
            }
            activeRecording = nil; recordingToken = nil; recordingState.reset(); busy = false; updateRecordingStatus()
            if quitAfterRecording { NSApp.terminate(nil) }
        }
    }
    private func take(_ request: CaptureRequest, remember: Bool) {
        guard !busy else { return }
        busy = true
        // 閉じたパネルも列挙・合成が終わるまで保持し、ウィンドウ番号で確実に除外する。
        let excluded = CaptureWindowExclusion.windows()
        let snapshot = config
        let downscale = overlay.state.effectiveDownscale(config: snapshot)
        let frozen = overlay.frozen
        // 止めた画面が無ければ、選択画面を閉じてから実画面を撮る。取り終えるまでアップデートのアラートを出さない。
        // 選択画面が閉じた瞬間に待ちが解けないよう、閉じる前に立てる。
        capturingScreen = frozen == nil
        overlay.close()
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: request.rect.midX, y: request.rect.midY)) }
        let work = thumbnails.backgroundWork
        work.begin(.captureSave)
        Task {
            defer { work.end(.captureSave); capturingScreen = false }
            do {
                let captured = if let frozen {
                    try await Task.detached(priority: .userInitiated) {
                        try CaptureService.image(for: request, downscale: downscale, frozen: frozen)
                    }.value
                } else {
                    try await capture.image(for: request, downscale: downscale, excluding: excluded)
                }
                capturingScreen = false
                let image = captured.image
                // エンコードとディスク書き込みはメインスレッドを塞がない。
                let (data, saved) = try await Task.detached(priority: .userInitiated) {
                    let data = try WebPEncoder.encode(image, quality: snapshot.quality, lossless: snapshot.lossless)
                    let saved = try ArtifactStore.save(data: data, kind: .webP, directory: snapshot.outputURL(), pattern: snapshot.fileName)
                    return (data, saved)
                }.value
                let url = saved.url
                if saved.usedDefaultName { addWarning(CaptureFileNaming.fallbackWarning) }
                let artifact = SharedArtifact(url: url, kind: .webP, width: image.width, height: image.height, byteCount: data.count,
                    pixelScale: captured.scale, captureFrame: request.rect)
                let copied = snapshot.clipboard.copiesAutomatically && ClipboardWriter.copy(artifact, data: data, mode: snapshot.clipboard)
                if remember { persistLast(request.rect) }
                thumbnails.setSuspended(false)
                thumbnails.add(artifact, image: image, copied: copied, seconds: snapshot.thumbnailSeconds, screen: screen)
            } catch {
                thumbnails.setSuspended(false)
                alert("撮影できませんでした", error.localizedDescription)
            }
            busy = false
        }
    }
    private func persistLast(_ rect: CGRect) {
        lastArea = LastArea(rect: rect)
        do { try lastArea?.save(to: lastURL) }
        catch { addWarning("前回範囲を保存できません: \(error.localizedDescription)") }
    }
    @objc private func openFolder() {
        do {
            try FileManager.default.createDirectory(at: config.outputURL(), withIntermediateDirectories: true)
            NSWorkspace.shared.open(config.outputURL())
        } catch { alert("保存フォルダを開けません", error.localizedDescription) }
    }
    @objc private func checkForUpdates() { updater.checkForUpdates() }
    @objc private func openDocumentation() {
        openDocumentationURL(URL(string: "https://github.com/tadashi-aikawa/utsushie/blob/main/README.md")!)
    }
    /// ファイルへ書く作業はカードや一覧の寿命と切り離して`backgroundWork`で数える。
    private var updateWorkState: UpdateWorkState {
        UpdateWorkState(recording: recordingState.phase, stoppingStream: stoppingStream, fileWork: thumbnails.backgroundWork.count,
                        editorOpen: thumbnails.hasEditorOpen, selecting: freezing || overlay.isVisible, capturingScreen: capturingScreen)
    }
    /// .tomlを開く既定のアプリが無いか開けなければ、テキストエディットで開く。
    @objc private func openConfig() {
        let url = configURL
        do { try ConfigLoader.ensureFileExists(at: url) }
        catch { openConfigFailed(error.localizedDescription); return }
        if NSWorkspace.shared.urlForApplication(toOpen: url) != nil, NSWorkspace.shared.open(url) { return }
        guard let textEdit = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
            openConfigFailed(url.path); return
        }
        NSWorkspace.shared.open([url], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            let message = error.localizedDescription
            Task { @MainActor in self.openConfigFailed("\(message)\n\n\(url.path)") }
        }
    }
    private func openConfigFailed(_ detail: String) {
        NSApp.activate()
        let alert = NSAlert(); alert.messageText = "設定ファイルを開けません"; alert.informativeText = detail; alert.alertStyle = .warning
        alert.runModal()
    }
    private func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") { NSWorkspace.shared.open(url) }
    }
    private func alert(_ title: String, _ body: String) {
        NSApp.activate()
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = body; alert.runModal()
    }
    @objc private func quitApp() {
        if recordingState.phase != .idle {
            quitAfterRecording = true
            if recordingState.phase == .starting { recordingStartTask?.cancel() }
            else { stopRecording() }
        } else { NSApp.terminate(nil) }
    }
}
