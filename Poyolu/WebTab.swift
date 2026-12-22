import Observation
import PoyoluCore
import UIKit
import WebKit

/// What a web view needs from the rest of the app. Implemented by BrowserModel.
@MainActor
protocol WebTabHost: AnyObject {
    /// The content rule lists for a page (none where blocking is off for its site).
    func contentRuleLists(for url: URL?, mode: BrowsingMode) -> [WKContentRuleList]
    func countsResources(for url: URL?, mode: BrowsingMode) -> Bool
    func blocksPopup(_ destination: URL, from page: URL, mode: BrowsingMode) -> Bool
    func shields(for url: URL?, mode: BrowsingMode) -> ShieldPolicy
    var externalAppSetting: ExternalAppSetting { get }
    func sitePreferences(for url: URL?) -> SitePreferences
    func hiddenItems(for url: URL?, mode: BrowsingMode) -> [String]
    func desktopLayout(for url: URL?, mode: BrowsingMode) -> DesktopLayout
    func scriptletSource(for url: URL?, mode: BrowsingMode) -> String?
    /// For Private tabs: the persistent store a URL should use (a Stay Signed
    /// In exception), or nil for a throwaway in-memory store.
    func privateStoreID(for url: URL?) -> UUID?
    func transientPrivateStore() -> WKWebsiteDataStore

    func webTabPageChanged(_ tab: WebTab)
    func webTabDidFinishLoad(_ tab: WebTab)
    /// A long-pressed link's preview: a web view already loading it, shown
    /// as the system link menu's preview (Quick Peek).
    func webTab(_ tab: WebTab, previewFor url: URL) -> WebTab
    /// One of the link menu's actions.
    func existingTab(for url: URL, from source: WebTab) -> UUID?
    func webTab(_ tab: WebTab, linkAction action: LinkAction, url: URL)
    /// The link menu closed (its preview can go unless it was kept).
    func webTabLinkMenuEnded(_ tab: WebTab)
    /// Settings: darken every site that has no dark look of its own.
    var darkPagesEverywhere: Bool { get }
    /// Settings: HTTPS-only mode.
    var httpsOnly: Bool { get }
    /// The person hid an item with Hide Distracting Items.
    func webTab(_ tab: WebTab, hidItem selector: String, on url: URL)
    /// "Copy Link to Highlight" from the text selection menu.
    func webTab(_ tab: WebTab, copiedHighlightLink url: URL)
    /// HTTPS-only: a site couldn't be reached securely; ask before its
    /// insecure version.
    func webTab(_ tab: WebTab, couldNotUpgrade insecureURL: URL)
    func webTab(_ tab: WebTab, wantsToOpenExternal url: URL, userTapped: Bool)
    func webTab(_ tab: WebTab, wantsNewTabWith request: URLRequest)
    func webTab(_ tab: WebTab, needsStore storeID: UUID?, toLoad url: URL)
    func webTab(_ tab: WebTab, startedDownload download: WKDownload)
    func webTabConfirmPrivateDownload(_ tab: WebTab, filename: String) async -> Bool
    func webTab(_ tab: WebTab, loadedResources resources: [(URL, FilterResourceType)], pageURL: URL)
    /// Whether this build can use passkeys in web pages.
    var passkeysAvailable: Bool { get }
    /// A page's passkey request failed in a build without passkey support.
    func webTabPasskeyFailed(_ tab: WebTab)
    /// The user pinched in on a page that can't zoom out further.
    func webTabWantsTabOverview(_ tab: WebTab)
}

/// A live web view for one tab (or a Quick Peek sheet) plus the page state
/// the UI shows. Web views stay alive while their tab is open, so switching
/// tabs never reloads a page.
///
/// Observable per property: a view that shows the title isn't redrawn when
/// the load progress ticks, and nothing is redrawn while scrolling unless
/// the scroll direction flips.
@MainActor
@Observable
final class WebTab: NSObject, Identifiable {
    /// Identity of this web view instance (used to present Quick Peek sheets).
    let id = UUID()
    /// The tab this web view belongs to. Nil while it is shown in Quick Peek.
    @ObservationIgnored var tabID: UUID?
    let mode: BrowsingMode
    /// For Private tabs using a Stay Signed In store; nil = in-memory store.
    let privateStoreID: UUID?
    let profileID: UUID?
    let webView: WKWebView
    let icons: SiteIcons
    @ObservationIgnored private var iconTask: Task<Void, Never>?
    @ObservationIgnored weak var host: WebTabHost?

    private(set) var title = ""
    private(set) var url: URL?
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var progress: Double = 0
    var blockedCount = 0
    var blockedHosts: [String: Int] = [:]
    var stoppedNavigations = 0
    /// True while the user scrolls down a page (used to tuck the toolbar away).
    private(set) var isScrollingDown = false
    private(set) var toolbarProgress: CGFloat = 0
    func resetToolbar() { toolbarProgress = 0; isScrollingDown = false }
    private(set) var transitionFailed = false
    private(set) var committedFrame = false
    /// A small picture of the visible page, for the drifting background and
    /// the tab overview's cards.
    private(set) var snapshot: UIImage?
    private var snapshotNavigationRevision: UInt64?
    /// The colour the page asks browsers to use (its theme colour, or the
    /// colour behind its content), for tinting the island.
    private(set) var siteColor: UIColor?
    /// WebKit resolves the page canvas independently of the toolbar theme.
    private(set) var pageSurface: UIColor = .white
    /// How far a pinch-in has shrunk the page (1 = not pinching), so the
    /// page follows the fingers toward the tab grid, as in Safari.
    @ObservationIgnored private var pinchAnchor: CGPoint?
    private(set) var pinchPose: OverviewPinch.Pose?
    private(set) var pinchScale: CGFloat = 1
    /// True while fingers are on the glass for that pinch.
    private(set) var isPinching = false
    /// True while Hide Distracting Items is picking things to hide.
    private(set) var isHidingItems = false
    @ObservationIgnored private var hideRenderRevision = 0
    @ObservationIgnored private weak var hideEffect: DissolveView?

    let pageTranslation = PageTranslation()

    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var lastScrollOffset: CGFloat = 0
    @ObservationIgnored private var pageFinishedLoading = false
    @ObservationIgnored private var countedResources = Set<String>()
    private let messageProxy = ScriptMessageProxy()
    private static let observationWorld = WKContentWorld.world(name: "PoyoluObservation")
    private static let hideWorld = WKContentWorld.world(name: "PoyoluHideTools")
    @ObservationIgnored private var hideNonce: UUID?
    @ObservationIgnored private var lastSnapshot: CFTimeInterval = 0
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?
    @ObservationIgnored private var needsPageShot = false
    @ObservationIgnored private var snapshotSequence: UInt64 = 0
    @ObservationIgnored private var pinchEpoch = 0
    @ObservationIgnored private var pinchOrigin: CGPoint?
    @ObservationIgnored private var restoreScrolling = false
    /// HTTPS-only: the plain-HTTP address now being tried securely.
    @ObservationIgnored private var upgradedFrom: URL?
    private let refreshControl = UIRefreshControl()
    /// Pinch in on the page to see all tabs (see init).
    let pagePinch = UIPinchGestureRecognizer()
    /// Whether the content rule lists are installed, and which set.
    @ObservationIgnored private var installedRuleLists: [WKContentRuleList] = []
    /// iOS stopped this page's content process while it wasn't on screen.
    @ObservationIgnored private var contentProcessEnded = false
    /// When the current main-frame navigation started, for Settings › Performance.
    @ObservationIgnored private var navigationStart: CFTimeInterval?
    @ObservationIgnored private(set) var readerNavigationRevision: UInt64 = 0

    init(mode: BrowsingMode, privateStoreID: UUID? = nil, profileID: UUID? = nil, host: WebTabHost?) {
        self.mode = mode
        icons = mode == .private ? SiteIcons() : .normal
        self.profileID = mode == .normal ? profileID : nil
        self.privateStoreID = mode == .private ? privateStoreID : nil
        self.host = host
        let configuration = WKWebViewConfiguration()
        // All Private views (including previews) use the browser's current
        // session policy. Normal views never consult the Private session.
        if mode == .private {
            if let privateStoreID {
                configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: privateStoreID)
            } else {
                configuration.websiteDataStore = host?.transientPrivateStore() ?? .nonPersistent()
            }
        } else {
            configuration.websiteDataStore = SignInStores.store(for: profileID)
        }
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        // Look like Mobile Safari to sites, not like an in-app web view.
        configuration.applicationNameForUserAgent = SafariUserAgent.applicationName
        configuration.preferences.isElementFullscreenEnabled = true
        // Pages can't open windows on their own; only user taps reach
        // createWebViewWith, which opens a new tab.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let pageView = PoyoluWebView(frame: .zero, configuration: configuration)
        webView = pageView
        super.init()
        pageView.owner = self

        messageProxy.target = self
        configuration.userContentController.add(messageProxy, contentWorld: Self.observationWorld, name: PageScripts.resourceMessage)
        configuration.userContentController.add(messageProxy, contentWorld: Self.observationWorld, name: PageScripts.nativeCanvasMessage)
        configuration.userContentController.add(messageProxy, name: PageScripts.passkeyMessage)
        configuration.userContentController.add(messageProxy, contentWorld: Self.hideWorld, name: PageTools.hideMessage)
        webView.allowsBackForwardNavigationGestures = true
        webView.isFindInteractionEnabled = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.scrollView.delegate = self
        // The pinch is attached by WebViewHost to the view that holds the
        // page, not to the WKWebView: recognizers inside the web view are
        // held back by WebKit's touch-deferring recognizers until the page's
        // own touch handlers answer. Right after launch, while a restored
        // page is still loading, that deferral and ours crashed UIKit
        // (insertObject nil in _delayTouchesForEvent) on the first pinch.
        pagePinch.addTarget(self, action: #selector(handlePinch(_:)))
        pagePinch.delegate = self
        pagePinch.cancelsTouchesInView = false
        pagePinch.delaysTouchesEnded = false
        pagePinch.delaysTouchesBegan = false
        refreshControl.addTarget(self, action: #selector(pulledToRefresh), for: .valueChanged)
        webView.scrollView.refreshControl = refreshControl
        observeWebView()
    }

    // MARK: - Snapshot

    /// A single capture feeds both the live card and (at the top of a normal
    /// page) its saved preview. WKSnapshotConfiguration takes points, so ask
    /// for only the pixels the card needs, even on a 3x screen.
    func captureSnapshot(force: Bool = false) {
        let now = CACurrentMediaTime()
        let scroll = webView.scrollView
        guard let window = webView.window, webView.bounds.width > 1, webView.bounds.height > 1,
              let page = webView.url else { return }
        if !force {
            guard window.windowScene?.activationState == .foregroundActive,
                  !webView.isLoading, !scroll.isTracking, !scroll.isDecelerating,
                  !scroll.isZooming, !isPinching else { return }
        }
        let save = needsPageShot && !webView.isLoading && mode == .normal && tabID != nil
            && PageShots.shared.isEnabled && ["http", "https"].contains(page.scheme?.lowercased() ?? "")
            && scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 60
        guard force || save || snapshotNavigationRevision != readerNavigationRevision
                || now - lastSnapshot > 1.2 else { return }
        lastSnapshot = now
        snapshotSequence &+= 1
        let sequence = snapshotSequence
        let revision = readerNavigationRevision
        let configuration = WKSnapshotConfiguration()
        let pixels = save ? 600.0 : 400.0
        configuration.snapshotWidth = NSNumber(value: pixels / Double(max(window.traitCollection.displayScale, 1)))
        configuration.afterScreenUpdates = save || force
        webView.takeSnapshot(with: configuration) { [weak self] image, _ in
            guard let image, let self, self.snapshotSequence == sequence,
                  self.readerNavigationRevision == revision, self.webView.url == page else { return }
            if save, self.needsPageShot, self.mode == .normal, !self.webView.isLoading,
               self.webView.scrollView.contentOffset.y <= -self.webView.scrollView.adjustedContentInset.top + 60 {
                self.needsPageShot = false
                PageShots.shared.save(image, for: page, profileID: self.profileID)
            }
            Self.downscaleQueue.async { [weak self] in
                let small: UIImage
                if let cg = image.cgImage, cg.width == 400, image.imageOrientation == .up {
                    small = UIImage(cgImage: cg, scale: 1, orientation: .up)
                } else {
                    let target = CGSize(width: 400, height: max(1, (400 * image.size.height / max(image.size.width, 1)).rounded()))
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 1
                    format.opaque = true
                    small = UIGraphicsImageRenderer(size: target, format: format).image { _ in
                        image.draw(in: CGRect(origin: .zero, size: target))
                    }
                }
                Task { @MainActor [weak self] in
                    guard let self, self.snapshotSequence == sequence,
                          self.readerNavigationRevision == revision, self.webView.url == page else { return }
                    self.snapshotNavigationRevision = revision
                    self.snapshot = small
                }
            }
        }
    }

    nonisolated private static let downscaleQueue = DispatchQueue(label: "Poyolu.snapshots", qos: .utility)

    /// One pending snapshot at a time: a burst of scroll ends asks for one.
    private func scheduleSnapshot(after delay: Double) {
        snapshotTask?.cancel()
        // Keep the final overview thumbnail current after a short scroll.
        let remaining = snapshotNavigationRevision == readerNavigationRevision
            ? lastSnapshot + 1.21 - CACurrentMediaTime() : 0
        let wait = max(delay, remaining)
        snapshotTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.captureSnapshot()
        }
    }

    // MARK: - Pinch to see all tabs

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        // The host itself shrinks. Read subsequent movement in window coordinates.
        if gesture.state == .began {
            pinchAnchor = gesture.location(in: gesture.view)
        }
        if gesture.state == .began || (gesture.state == .changed && isPinching),
           gesture.numberOfTouches == 2, let anchor = pinchAnchor, let window = gesture.view?.window {
            pinchPose = OverviewPinch.Pose(scale: gesture.scale, anchor: anchor,
                                           midpoint: gesture.location(in: window))
        }
        updateOverviewPinch(state: gesture.state, scale: gesture.scale)
    }

    func updateOverviewPinch(state: UIGestureRecognizer.State, scale: CGFloat) {
        switch state {
        case .began:
            pinchEpoch &+= 1
            let epoch = pinchEpoch
            let scroll = webView.scrollView
            if pinchOrigin == nil { pinchOrigin = scroll.contentOffset }
            isPinching = true
            pinchScale = scale
            // Never disable recognizers during UIKit touch dispatch (iOS 27).
            // The scroll delegate holds the origin until this turn runs.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pinchEpoch == epoch, self.isPinching else { return }
                let scroll = self.webView.scrollView
                if scroll.isScrollEnabled {
                    self.restoreScrolling = true
                    scroll.isScrollEnabled = false
                }
                if let origin = self.pinchOrigin { scroll.setContentOffset(origin, animated: false) }
                self.captureSnapshot(force: true)
            }
        case .changed:
            if isPinching { pinchScale = scale }
        case .ended, .cancelled, .failed:
            guard isPinching else { return }
            let commit = OverviewPinch.commit(scale: scale, cancelled: state != .ended)
            let epoch = pinchEpoch
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pinchEpoch == epoch else { return }
                self.endOverviewPinch()
                if commit { self.host?.webTabWantsTabOverview(self) }
            }
        default: break
        }
    }

    func endOverviewPinch() {
        guard isPinching else { return }
        pinchEpoch &+= 1
        let scroll = webView.scrollView
        let origin = pinchOrigin
        pinchOrigin = nil
        if restoreScrolling { scroll.isScrollEnabled = true }
        restoreScrolling = false
        if let origin, scroll.contentOffset != origin { scroll.setContentOffset(origin, animated: false) }
        isPinching = false
        pinchAnchor = nil
        pinchPose = nil
        pinchScale = 1
    }

    // MARK: - Pull to refresh

    @objc private func pulledToRefresh() {
        if webView.url != nil {
            webView.reload()
        } else if let url {
            load(url)
        } else {
            refreshControl.endRefreshing()
        }
    }

    private func endRefreshing() {
        if refreshControl.isRefreshing { refreshControl.endRefreshing() }
    }

    // MARK: - Site colour

    @ObservationIgnored private var lastCleanedLink: URL?
    @ObservationIgnored private var provisionalAppearance: WKNavigation?
    @ObservationIgnored private var committedPage: URL?
    @ObservationIgnored private var restoringHistory = false
    @ObservationIgnored private var appearance = PoyoluPageAppearance()

    // The selected shade is the provisional canvas. An already-dark document
    // may report its own opaque dark colour only after its revision is bound.
    private func prepareAppearance(for destination: URL?) {
        let next = PoyoluPageAppearance(shade: wantsDark(for: destination) ? DarkShade.current : nil)
        guard next.shade != appearance.shade else { return }
        appearance = next
        next.apply(to: webView)
        updateSiteColor()
    }

    private func resetNativeCanvas() {
        guard appearance.nativeCanvas != nil else { return }
        appearance.nativeCanvas = nil
        appearance.apply(to: webView)
        updateSiteColor()
    }

    private func bindNativeCanvas() {
        guard appearance.shade != nil, committedPage != nil, provisionalAppearance == nil else { return }
        // String token avoids JavaScript precision loss and rejects stale callbacks
        // even for consecutive navigations to the same URL.
        let token = String(readerNavigationRevision)
        webView.evaluateJavaScript("globalThis.__poyoluAppearance?.bindCanvas('\(token)')",
                                   in: nil, in: Self.observationWorld, completionHandler: nil)
    }

    fileprivate func receiveNativeCanvas(_ body: Any) {
        guard appearance.shade != nil, committedPage != nil, provisionalAppearance == nil,
              let payload = body as? [String: Any],
              let token = payload["token"] as? String,
              token == String(readerNavigationRevision) else { return }
        let color: UIColor?
        if payload["rgb"] is NSNull {
            color = nil
        } else if let rgb = payload["rgb"] as? [Double], rgb.count == 3,
                  rgb.allSatisfy({ $0.isFinite && (0...255).contains($0) }),
                  0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2] < 115 {
            color = UIColor(red: CGFloat(rgb[0] / 255), green: CGFloat(rgb[1] / 255),
                            blue: CGFloat(rgb[2] / 255), alpha: 1)
        } else {
            return
        }
        guard appearance.nativeCanvas != color else { return }
        appearance.nativeCanvas = color
        appearance.apply(to: webView)
        updateSiteColor()
    }

    private func wantsDark(for url: URL?) -> Bool {
        let prefs = host?.sitePreferences(for: url) ?? SitePreferences()
        return prefs.darkMode ?? (host?.darkPagesEverywhere ?? false)
    }

    private func updateSiteColor() {
        let canvas: UIColor? = webView.underPageBackgroundColor
        let surface = appearance.background ?? canvas ?? .white
        if surface != pageSurface { pageSurface = surface }
        if let dark = appearance.background {
            if dark != siteColor { siteColor = dark }
            return
        }
        let color = webView.themeColor ?? webView.underPageBackgroundColor
        // Ignore fully transparent colours; they'd make the island invisible.
        var alpha: CGFloat = 1
        color?.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        let usable = alpha > 0.2 ? color : nil
        if usable != siteColor { siteColor = usable }
    }

    private func observeWebView() {
        // WebKit posts these KVO changes on the main thread.
        observations = [
            webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                onMain { self?.syncPageIdentity() }
            },
            webView.observe(\.url, options: [.new]) { [weak self] _, _ in
                onMain { self?.syncPageIdentity() }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                onMain {
                    guard let self else { return }
                    let value = self.webView.canGoBack
                    if self.canGoBack != value { self.canGoBack = value }
                }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                onMain {
                    guard let self else { return }
                    let value = self.webView.canGoForward
                    if self.canGoForward != value { self.canGoForward = value }
                }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                onMain {
                    guard let self else { return }
                    let value = self.webView.isLoading
                    if self.isLoading != value { self.isLoading = value }
                }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
                onMain {
                    guard let self else { return }
                    let value = self.webView.estimatedProgress
                    if self.progress != value { self.progress = value }
                }
            },
            webView.observe(\.themeColor, options: [.new]) { [weak self] _, _ in
                onMain { self?.updateSiteColor() }
            },
            webView.observe(\.underPageBackgroundColor, options: [.new]) { [weak self] _, _ in
                onMain { self?.updateSiteColor() }
            },
        ]
    }

    /// Copies WebKit's state, writing only what changed so views that read a
    /// value are only redrawn when it really moves.
    private func syncPageIdentity() {
        let newTitle = webView.title ?? ""
        let newURL = webView.url ?? url
        guard title != newTitle || url != newURL else { return }
        if title != newTitle { title = newTitle }
        if url != newURL { url = newURL }
        host?.webTabPageChanged(self)
    }

    // MARK: - Commands

    func load(_ url: URL) {
        self.url = url
        prepareAppearance(for: url)
        contentProcessEnded = false
        refreshContentRules(for: url)
        // Web navigations get their scripts in decidePolicyFor after URL
        // cleaning and store selection. Other schemes bypass that path.
        if !["https", "http"].contains(url.scheme?.lowercased() ?? "") {
            prepareScripts(for: url)
        }
        applyDesktopMode(for: url)
        webView.load(URLRequest(url: url))
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func reloadOrStop() {
        if webView.isLoading {
            webView.stopLoading()
        } else if webView.url != nil {
            webView.reload()
        } else if let url {
            load(url)
        }
    }

    func showFind() {
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    /// Re-applies per-site preferences after the user changes one.
    func applySitePreferences(reloadForDesktopChange: Bool) {
        let prefs = host?.sitePreferences(for: url) ?? SitePreferences()
        webView.pageZoom = prefs.zoom ?? 1.0
        let previous = installedScripts?.dark
        prepareAppearance(for: url)
        prepareScripts(for: url)
        let next = installedScripts?.dark
        if previous != next {
            webView.evaluateJavaScript(next ?? PageScripts.setDarkMode(false),
                                       in: nil, in: Self.observationWorld, completionHandler: nil)
            bindNativeCanvas()
        }
        runHideScript(PageTools.siteStyle(css: prefs.customCSS, hidden: host?.hiddenItems(for: url, mode: mode) ?? []))
        if reloadForDesktopChange {
            applyDesktopMode(for: url)
            webView.reloadFromOrigin()
        }
    }

    /// Installs the content rule lists that apply to a page (the current
    /// one by default), touching WebKit only when they differ.
    func refreshContentRules(for pageURL: URL? = nil) {
        let lists = host?.contentRuleLists(for: pageURL ?? url, mode: mode) ?? []
        guard lists.count != installedRuleLists.count
            || zip(lists, installedRuleLists).contains(where: { $0 !== $1 }) else { return }
        let controller = webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        for list in lists { controller.add(list) }
        installedRuleLists = lists
    }

    /// Reloads a page whose content process iOS ended while it was hidden.
    func reloadIfContentProcessEnded() {
        guard contentProcessEnded else { return }
        contentProcessEnded = false
        if webView.url != nil { webView.reload() } else if let url { load(url) }
    }

    /// Picture in Picture for this page's video (see PageScripts). Script
    /// run by the app counts as a tap for WebKit, which PiP needs.
    @discardableResult
    func pictureInPicture(_ action: String) async -> String {
        (try? await webView.evaluateJavaScript(PageScripts.pictureInPicture(action)) as? String) ?? "none"
    }

    func extractReaderArticle() async -> ReaderArticle? {
        guard let result = try? await webView.evaluateJavaScript(PageScripts.readerExtraction, in: nil, contentWorld: Self.observationWorld) as? String,
              let data = result.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ReaderArticle.self, from: data)
    }

    /// Releases the page. Called when its tab closes.
    func tearDown() {
        endOverviewPinch()
        iconTask?.cancel()
        if mode == .private { icons.clear() }
        pageTranslation.documentReplaced(on: self)
        observations.removeAll()
        snapshotTask?.cancel()
        needsPageShot = false
        readerNavigationRevision &+= 1
        hideEffect?.removeFromSuperview()
        hideNonce = nil
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: PageScripts.resourceMessage, contentWorld: Self.observationWorld)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: PageScripts.nativeCanvasMessage, contentWorld: Self.observationWorld)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: PageScripts.passkeyMessage)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: PageTools.hideMessage,
                                                                                 contentWorld: Self.hideWorld)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.scrollView.delegate = nil
        webView.removeFromSuperview()
    }

    // MARK: - Per-navigation setup

    /// Installs the scripts for the page about to load: the resource
    /// observer, the site's dark mode and any scriptlets for its host.
    /// Rebuilds the scripts later loads of this page start with.
    func refreshPageScripts() { prepareScripts(for: url) }

    func refreshShieldSettings() {
        let previous = installedScripts
        refreshPageScripts()
        guard let installedScripts, webView.url != nil else { return }
        if installedScripts.cookies != previous?.cookies {
            let banners = installedScripts.cookies ? PageTools.cookieBanners : "window.__poyoluStopBanners?.()"
            webView.evaluateJavaScript(banners, in: nil, in: Self.observationWorld, completionHandler: nil)
        }
        let current = installedScripts.countResources
        guard current != previous?.countResources else { return }
        let change = current ? PageScripts.resourceEstimate(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
                             : "window.__poyoluStopEstimate?.()"
        webView.evaluateJavaScript(change, in: nil, in: Self.observationWorld, completionHandler: nil)
        if !current {
            countedResources.removeAll()
            blockedHosts.removeAll()
            blockedCount = 0
        }
    }

    private struct Scripts: Equatable {
        let countResources: Bool
        let viewport: String?
        let dark: String?
        let scriptlets: String?
        let watchPasskeys: Bool
        let cookies: Bool
        let style: String?
    }

    @ObservationIgnored private var installedScripts: Scripts?

    private func prepareScripts(for url: URL?) {
        let prefs = host?.sitePreferences(for: url) ?? SitePreferences()
        let hidden = host?.hiddenItems(for: url, mode: mode) ?? []
        let forced = host?.desktopLayout(for: url, mode: mode) == .forced
        let dark = prefs.darkMode ?? (host?.darkPagesEverywhere ?? false)
        let policy = host?.shields(for: url, mode: mode)
        let scripts = Scripts(
            countResources: url?.host != nil && policy?.estimates == true,
            viewport: forced ? url.flatMap(PageScripts.forceDesktopViewport(for:)) : nil,
            dark: dark ? PageScripts.setDarkMode(true) : nil,
            scriptlets: host?.scriptletSource(for: url, mode: mode),
            watchPasskeys: host?.passkeysAvailable == false,
            cookies: policy?.banners == true,
            style: prefs.customCSS?.isEmpty == false || !hidden.isEmpty
                ? PageTools.siteStyle(css: prefs.customCSS, hidden: hidden) : nil)
        // Compare the complete sources, including the URL guard in scriptlets.
        // A host-only cache could apply a script to an exempt path.
        guard installedScripts != scripts else { return }
        installedScripts = scripts
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        let observer = scripts.countResources
            ? PageScripts.resourceEstimate(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled) : PageScripts.interactions
        controller.addUserScript(WKUserScript(source: observer, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: Self.observationWorld))
        if let viewport = scripts.viewport {
            controller.addUserScript(WKUserScript(source: viewport, injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: true, in: Self.observationWorld))
        }
        // Dark Page: on for this site, or for every site without a dark
        // look of its own (Settings), unless switched off for this site.
        if let source = scripts.dark {
            controller.addUserScript(WKUserScript(source: source,
                                                  injectionTime: .atDocumentStart, forMainFrameOnly: true,
                                                  in: Self.observationWorld))
        }
        if let scriptlets = scripts.scriptlets {
            controller.addUserScript(WKUserScript(source: scriptlets, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if scripts.watchPasskeys {
            controller.addUserScript(WKUserScript(source: PageScripts.passkeyWatcher, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if scripts.cookies {
            controller.addUserScript(WKUserScript(source: PageTools.cookieBanners, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.observationWorld))
        }
        if let style = scripts.style {
            controller.addUserScript(WKUserScript(source: style,
                                                  injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.hideWorld))
        }
    }

    private func applyDesktopMode(for url: URL?) {
        applyContentMode(for: url, to: webView.configuration.defaultWebpagePreferences)
    }

    private func applyContentMode(for url: URL?, to preferences: WKWebpagePreferences) {
        let desktop = (host?.desktopLayout(for: url, mode: mode) ?? .mobile) != .mobile
        let userAgent = DesktopSiteRequest.userAgent(for: url, enabled: desktop, systemVersion: ProcessInfo.processInfo.operatingSystemVersion)
        // Use WebKit's native layout mode, but also send an explicit desktop
        // UA: servers can choose mobile markup before any layout happens.
        preferences.preferredContentMode = userAgent == nil ? .mobile : .desktop
        if webView.customUserAgent != userAgent {
            webView.customUserAgent = userAgent
        }
    }

    private func secondsSinceUserInteraction() async -> Double? {
        guard let value = try? await webView.evaluateJavaScript(PageScripts.secondsSinceInteraction, in: nil, contentWorld: Self.observationWorld) as? Double,
              value >= 0 else { return nil }
        return value
    }

    fileprivate func receivedResources(_ body: Any) {
        // A page reports at most a few thousand addresses (see pageObserver);
        // past that, counting them isn't worth the work.
        guard let pageURL = url, host?.countsResources(for: pageURL, mode: mode) == true, countedResources.count < 1200,
              let entries = body as? [[String: String]] else { return }
        var resources: [(URL, FilterResourceType)] = []
        for entry in entries {
            if countedResources.count >= 1200 { break }
            guard let string = entry["u"], countedResources.insert(string).inserted,
                  let resourceURL = URL(string: string) else { continue }
            resources.append((resourceURL, FilterResourceType(rawValue: entry["t"] ?? "") ?? .raw))
        }
        if !resources.isEmpty { host?.webTab(self, loadedResources: resources, pageURL: pageURL) }
    }
}

// MARK: - Hide Distracting Items and highlight links

extension WebTab {
    /// Starts or ends Hide Distracting Items on this page.
    func setHidingItems(_ on: Bool) {
        guard on != isHidingItems else { return }
        isHidingItems = on
        if on {
            let nonce = UUID()
            hideNonce = nonce
            runHideScript(PageTools.hideMode + ";" + PageTools.hideStart(nonce.uuidString))
        } else {
            hideNonce = nil
            runHideScript(PageTools.hideStop)
        }
    }

    private func runHideScript(_ script: String) {
        webView.evaluateJavaScript(script, in: nil, in: Self.hideWorld, completionHandler: nil)
    }

    func refreshHiddenItems() {
        hideRenderRevision &+= 1
        hideEffect?.removeFromSuperview()
        refreshPageScripts()
        runHideScript(PageTools.hideCancel + ";" + PageTools.siteStyle(
            css: host?.sitePreferences(for: url).customCSS,
            hidden: host?.hiddenItems(for: url, mode: mode) ?? []
        ))
    }

    /// Accept only the active picker's message on its current origin.
    fileprivate func hideItem(_ body: Any, origin: WKSecurityOrigin) {
        guard isHidingItems, let nonce = hideNonce, let revisionURL = webView.url,
              revisionURL == url, let scheme = revisionURL.scheme?.lowercased(),
              let pageHost = revisionURL.host,
              scheme == origin.protocol.lowercased(),
              SiteKey.normalizedHost(pageHost) == SiteKey.normalizedHost(origin.host),
              (revisionURL.port ?? (scheme == "https" ? 443 : 80))
                == (origin.port == 0 ? (scheme == "https" ? 443 : 80) : origin.port),
              let host, let info = body as? [String: Any], info["nonce"] as? String == nonce.uuidString,
              let selector = info["selector"] as? String, !selector.isEmpty, selector.utf8.count <= 4096 else { return }
        host.webTab(self, hidItem: selector, on: revisionURL)
        let renderRevision = hideRenderRevision
        let navigationRevision = readerNavigationRevision
        let commit = PageTools.hideCommit(
            nonce: nonce.uuidString, selector: selector,
            css: host.sitePreferences(for: revisionURL).customCSS,
            hidden: host.hiddenItems(for: revisionURL, mode: mode)
        )
        guard !UIAccessibility.isReduceMotionEnabled,
              let x = info["x"] as? Double, let y = info["y"] as? Double,
              let width = info["w"] as? Double, let height = info["h"] as? Double,
              let viewport = info["vw"] as? Double, viewport >= 1,
              [x, y, width, height, viewport].allSatisfy({ $0.isFinite }) else {
            runHideScript(commit)
            return
        }
        let inset = webView.scrollView.adjustedContentInset
        let scale = max(1, webView.bounds.width - inset.left - inset.right) / viewport
        let rect = CGRect(x: x * scale + inset.left, y: y * scale + inset.top,
                          width: width * scale, height: height * scale).intersection(webView.bounds)
        guard !rect.isNull, rect.width >= 2, rect.height >= 2, webView.window != nil else {
            runHideScript(commit)
            return
        }
        let config = WKSnapshotConfiguration()
        config.rect = rect
        config.afterScreenUpdates = true
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            onMain {
                guard let self, self.hideRenderRevision == renderRevision,
                      self.readerNavigationRevision == navigationRevision, self.webView.url == revisionURL else { return }
                if let image {
                    self.hideEffect?.removeFromSuperview()
                    let effect = DissolveView(image: image, frame: rect)
                    self.hideEffect = effect
                    self.webView.addSubview(effect)
                    effect.play()
                }
                self.runHideScript(commit)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
    }

    /// Copies a link that opens this page scrolled to, and highlighting,
    /// the selected text.
    fileprivate func copyHighlightLink() {
        guard let pageURL = url else { return }
        webView.evaluateJavaScript(PageTools.highlightFragment) { [weak self] result, _ in
            onMain {
                guard let self, let fragment = result as? String, !fragment.isEmpty else { return }
                let base = (self.host?.shields(for: pageURL, mode: self.mode).cleanLinks ?? true) ? LinkCleaner.clean(pageURL) : pageURL
                var parts = URLComponents(url: base, resolvingAgainstBaseURL: false)
                parts?.fragment = nil
                guard let plain = parts?.string, let link = URL(string: plain + "#:~:" + fragment) else { return }
                self.host?.webTab(self, copiedHighlightLink: link)
            }
        }
    }
}

/// The web view, with "Copy Link to Highlight" in the text selection menu.
final class PoyoluWebView: WKWebView {
    weak var owner: WebTab?

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        let anchor: UIMenu.Identifier? = [.standardEdit, .share, .lookup].first { builder.menu(for: $0) != nil }
        guard let anchor, owner != nil else { return }
        let action = UIAction(title: "Copy Link to Highlight", image: UIImage(systemName: "link")) { [weak self] _ in
            self?.owner?.copyHighlightLink()
        }
        builder.insertSibling(UIMenu(title: "", options: .displayInline, children: [action]), afterMenu: anchor)
    }
}

/// The dissolve Hide Distracting Items plays over an item as it goes:
/// the item breaks into small pieces that drift up and away, in a sweep
/// from its leading edge, while the page closes up beneath.
final class DissolveView: UIView {
    private let image: UIImage

    init(image: UIImage, frame: CGRect) {
        self.image = image
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = false
    }

    required init?(coder: NSCoder) { nil }

    func play() {
        guard let cgImage = image.cgImage else { removeFromSuperview(); return }
        let size = bounds.size
        // About a thousand pieces, never smaller than 3 points.
        let cell = max(3, (size.width * size.height / 1000).squareRoot().rounded(.up))
        let columns = Int((size.width / cell).rounded(.up)), rows = Int((size.height / cell).rounded(.up))
        let pixelScale = CGFloat(cgImage.width) / max(size.width, 1)
        let now = CACurrentMediaTime()
        let sweep = 0.42
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for row in 0..<rows {
            for column in 0..<columns {
                let frame = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
                    .intersection(bounds)
                guard !frame.isNull, let piece = cgImage.cropping(to: CGRect(x: frame.minX * pixelScale, y: frame.minY * pixelScale,
                                                                              width: frame.width * pixelScale, height: frame.height * pixelScale)) else { continue }
                let layer = CALayer()
                layer.frame = frame
                layer.contents = piece
                layer.contentsScale = pixelScale
                self.layer.addSublayer(layer)

                let progress = Double(frame.midX / max(size.width, 1))
                let delay = progress * sweep + Double.random(in: 0...0.12)
                let duration = Double.random(in: 0.55...0.85)
                let drift = CGPoint(x: CGFloat.random(in: 8...46) + cell, y: -CGFloat.random(in: 18...70))

                let move = CABasicAnimation(keyPath: "position")
                move.toValue = NSValue(cgPoint: CGPoint(x: frame.midX + drift.x, y: frame.midY + drift.y))
                let shrink = CABasicAnimation(keyPath: "transform")
                let spin = CATransform3DMakeRotation(CGFloat.random(in: -1.2...1.2), 0, 0, 1)
                shrink.toValue = NSValue(caTransform3D: CATransform3DScale(spin, 0.25, 0.25, 1))
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.toValue = 0
                let group = CAAnimationGroup()
                group.animations = [move, shrink, fade]
                group.beginTime = now + delay
                group.duration = duration
                group.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.7, 1)
                group.fillMode = .both
                group.isRemovedOnCompletion = false
                layer.add(group, forKey: "dissolve")
            }
        }
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + sweep + 0.12 + 0.9) { [weak self] in
            self?.removeFromSuperview()
        }
    }
}

// MARK: - Navigation

extension WebTab: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        guard let destination = navigationAction.request.url else { return (.allow, preferences) }
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        let userTapped = navigationAction.navigationType == .linkActivated

        if navigationAction.shouldPerformDownload {
            let name = DownloadNaming.sanitize(nil, fallbackURL: destination)
            let allowed = await approveDownload(named: name)
            return (allowed ? .download : .cancel, preferences)
        }

        switch LinkPolicy.externalLink(scheme: destination.scheme, isMainFrame: isMainFrame, userTapped: userTapped,
                                       setting: host?.externalAppSetting ?? .alwaysAsk, mode: mode) {
        case .loadInPage:
            break
        case .block:
            return (.cancel, preferences)
        case .ask:
            host?.webTab(self, wantsToOpenExternal: destination, userTapped: false)
            return (.cancel, preferences)
        case .open:
            host?.webTab(self, wantsToOpenExternal: destination, userTapped: true)
            return (.cancel, preferences)
        }

        guard isMainFrame, ["http", "https"].contains(destination.scheme?.lowercased() ?? "") else {
            return (.allow, preferences)
        }

        let opensNewWindow = navigationAction.targetFrame == nil
        if opensNewWindow, let source = webView.url, host?.blocksPopup(destination, from: source, mode: mode) == true {
            stoppedNavigations += 1
            return (.cancel, preferences)
        }
        if LinkPolicy.shouldLoadPrivateLinkInWebView(from: webView.url, to: destination,
                                                    mode: mode, isMainFrame: isMainFrame,
                                                    userTapped: userTapped, opensNewWindow: opensNewWindow) {
            if opensNewWindow, let host {
                host.webTab(self, wantsNewTabWith: navigationAction.request)
            } else {
                // A programmatic load suppresses Universal Link handoff. It
                // returns here as .other, then runs the usual site policies.
                pageFinishedLoading = false
                webView.load(navigationAction.request)
            }
            return (.cancel, preferences)
        }

        // HTTPS-only: go to the secure version of a plain-HTTP address
        // first; if that fails, the person is asked before the insecure one.
        if host?.httpsOnly == true, let secure = HTTPSOnly.upgrade(destination) {
            // The secure version sent us straight back to plain HTTP: it
            // has none that works. Ask instead of going round in circles.
            if let previous = upgradedFrom, previous.host == destination.host {
                upgradedFrom = nil
                host?.webTab(self, couldNotUpgrade: destination)
                return (.cancel, preferences)
            }
            upgradedFrom = destination
            webView.load(URLRequest(url: secure))
            return (.cancel, preferences)
        }
        if destination.scheme?.lowercased() == "https", upgradedFrom?.host != destination.host {
            upgradedFrom = nil
        }

        // Clean links: open the page without its tracking parameters. A
        // site that redirects straight back to them is let through, so it
        // can't loop.
        let kind = navigationAction.navigationType
        if host?.shields(for: destination, mode: mode).cleanLinks == true, (navigationAction.request.httpMethod ?? "GET").uppercased() == "GET",
           kind != .backForward, kind != .reload, kind != .formSubmitted, kind != .formResubmitted {
            let cleaned = LinkCleaner.clean(destination)
            if cleaned != destination, cleaned != lastCleanedLink {
                lastCleanedLink = cleaned
                webView.load(URLRequest(url: cleaned))
                return (.cancel, preferences)
            }
        }

        // Block scripts that bounce a loaded page to another site on their own.
        let type = navigationAction.navigationType
        // Both policies only consult the interaction timestamp for a
        // cross-site navigation. Keep the Private replay check against
        // WebKit's source URL even when the model has moved ahead.
        if pageFinishedLoading, type == .other,
           (mode == .private || SiteKey.site(for: url) != SiteKey.site(for: destination)) {
            let seconds = await secondsSinceUserInteraction()
            if host?.shields(for: url, mode: mode).popups != false,
               LinkPolicy.isUnsolicitedRedirect(from: url, to: destination, isMainFrame: true,
                                                isLinkActivation: false, isFormOrHistory: false,
                                                pageFinishedLoading: true, secondsSinceUserInteraction: seconds) {
                stoppedNavigations += 1
                return (.cancel, preferences)
            }
            if !opensNewWindow, LinkPolicy.shouldReplayPrivateScriptedLink(
                from: webView.url, to: destination, mode: mode, method: navigationAction.request.httpMethod,
                pageFinishedLoading: pageFinishedLoading, secondsSinceUserInteraction: seconds
            ) {
                // No user activation on the replacement load. Clear the
                // completed-page flag so the replacement cannot replay itself.
                pageFinishedLoading = false
                webView.load(navigationAction.request)
                return (.cancel, preferences)
            }
        }

        // Private tabs switch stores when entering or leaving a Stay Signed In site.
        if mode == .private, let host {
            let wanted = host.privateStoreID(for: destination)
            if wanted != privateStoreID {
                host.webTab(self, needsStore: wanted, toLoad: destination)
                return (.cancel, preferences)
            }
        }

        // Redirects that follow this navigation happen while it loads, so
        // they aren't mistaken for unsolicited ones.
        pageFinishedLoading = false
        refreshContentRules(for: destination)
        if !opensNewWindow {
            restoringHistory = navigationAction.navigationType == .backForward
            if wantsDark(for: destination) { prepareAppearance(for: destination) }
        }
        prepareScripts(for: destination)
        applyContentMode(for: destination, to: preferences)
        // JavaScript can be turned off per site from the page menu (Poyolu's
        // own page helpers, like dark mode, pause there too).
        preferences.allowsContentJavaScript = host?.shields(for: destination, mode: mode).javaScript ?? true
        return (.allow, preferences)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if let response = navigationResponse.response as? HTTPURLResponse,
           let disposition = response.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().hasPrefix("attachment") {
            return await downloadDecision(for: navigationResponse.response)
        }
        if !navigationResponse.canShowMIMEType {
            return await downloadDecision(for: navigationResponse.response)
        }
        if navigationResponse.isForMainFrame, let destination = navigationResponse.response.url {
            // Some server redirects do not re-run the action delegate. Lock
            // in the final page's blocking preferences before its resources load.
            refreshContentRules(for: destination)
            if wantsDark(for: destination) { prepareAppearance(for: destination) }
            prepareScripts(for: destination)
        }
        return .allow
    }

    private func downloadDecision(for response: URLResponse) async -> WKNavigationResponsePolicy {
        let name = DownloadNaming.sanitize(response.suggestedFilename, fallbackURL: response.url)
        let allowed = await approveDownload(named: name)
        return allowed ? .download : .cancel
    }

    /// Authorize a specific download before anything is written to staging.
    func approveDownload(named name: String) async -> Bool {
        guard mode == .private else { return true }
        let revision = readerNavigationRevision
        let allowed = await host?.webTabConfirmPrivateDownload(self, filename: name) ?? false
        return allowed && readerNavigationRevision == revision
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        host?.webTab(self, startedDownload: download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        host?.webTab(self, startedDownload: download)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        transitionFailed = false
        committedFrame = false
        snapshotTask?.cancel()
        needsPageShot = false
        readerNavigationRevision &+= 1
        if isHidingItems { setHidingItems(false) }
        hideEffect?.removeFromSuperview()
        pageTranslation.navigationStarted(on: self)
        provisionalAppearance = navigation
        resetNativeCanvas()
        if wantsDark(for: webView.url) { prepareAppearance(for: webView.url) }
        navigationStart = CACurrentMediaTime()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        committedFrame = true
        iconTask?.cancel()
        readerNavigationRevision &+= 1
        pageTranslation.documentReplaced(on: self)
        pageFinishedLoading = false
        if isHidingItems { setHidingItems(false) }
        hideEffect?.removeFromSuperview()
        countedResources.removeAll()
        if !blockedHosts.isEmpty { blockedHosts = [:] }
        if stoppedNavigations != 0 { stoppedNavigations = 0 }
        if blockedCount != 0 { blockedCount = 0 }
        webView.pageZoom = host?.sitePreferences(for: webView.url).zoom ?? 1.0
        provisionalAppearance = nil
        committedPage = webView.url
        prepareAppearance(for: committedPage)
        if restoringHistory {
            // A cached page can return without rerunning document-start
            // scripts. Its preference or shade may have changed since then.
            restoringHistory = false
            let source = PageScripts.setDarkMode(appearance.shade != nil)
            webView.evaluateJavaScript(source, in: nil, in: Self.observationWorld, completionHandler: nil)
        }
        bindNativeCanvas()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageFinishedLoading = true
        upgradedFrom = nil
        if let start = navigationStart, tabID != nil, mode == .normal {
            PerformanceLog.shared.recordPageLoad(host: AddressResolver.displayHost(for: webView.url),
                                                 seconds: CACurrentMediaTime() - start)
        }
        navigationStart = nil
        endRefreshing()
        updateSiteColor()
        // If document-start scripts were not yet installed at commit, bind now.
        bindNativeCanvas()
        host?.webTabDidFinishLoad(self)
        iconTask?.cancel()
        iconTask = Task { [icons, profileID, weak webView] in
            guard let webView, !Task.isCancelled else { return }
            await icons.discover(in: webView, profile: profileID)
        }
        needsPageShot = mode == .normal && tabID != nil && PageShots.shared.isEnabled
        if webView.window != nil { scheduleSnapshot(after: 0.8) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        transitionFailed = true
        if let current = provisionalAppearance, current === navigation {
            provisionalAppearance = nil
            restoringHistory = false
            prepareAppearance(for: committedPage ?? webView.url ?? url)
            bindNativeCanvas()
        }
        pageFinishedLoading = webView.url != nil
        endRefreshing()
        if let insecure = upgradedFrom, HTTPSOnly.isSecureConnectionFailure(error) {
            upgradedFrom = nil
            host?.webTab(self, couldNotUpgrade: insecure)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        transitionFailed = true
        pageFinishedLoading = true
        endRefreshing()
    }

    /// iOS ends background pages' content processes to free memory.
    /// Reloading them all at once just gets them ended again, so only the
    /// page on screen reloads now; the others reload when they're shown.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pageTranslation.documentReplaced(on: self)
        if webView.window != nil {
            webView.reload()
        } else {
            contentProcessEnded = true
        }
    }
}

// MARK: - UI

extension WebTab: WKUIDelegate {
    // A policy can refuse a request. It never grants access without WebKit.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        guard let host else { decisionHandler(.deny); return }
        let policy = host.shields(for: webView.url, mode: mode)
        let requester = host.shields(for: frame.request.url, mode: mode)
        let camera = policy.denyCamera || requester.denyCamera
        let mic = policy.denyMicrophone || requester.denyMicrophone
        switch type {
        case .camera: decisionHandler(camera ? .deny : .prompt)
        case .microphone: decisionHandler(mic ? .deny : .prompt)
        case .cameraAndMicrophone: decisionHandler(camera || mic ? .deny : .prompt)
        @unknown default: decisionHandler(.deny)
        }
    }

    @available(iOS 27.0, *)
    @objc(webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        guard let host else { decisionHandler(.deny); return }
        let deny = host.shields(for: webView.url, mode: mode).denyLocation ||
            host.shields(for: frame.request.url, mode: mode).denyLocation
        decisionHandler(deny ? .deny : .prompt)
    }

    /// Long-pressing a link shows ONE menu, the system's, with Quick Peek as
    /// its preview (the real page, loading live) and Poyolu's own actions
    /// under it. (Returning nil here would show WebKit's own link menu,
    /// which used to appear on top of a separate Quick Peek sheet.)
    func webView(_ webView: WKWebView, contextMenuConfigurationFor elementInfo: WKContextMenuElementInfo) async -> UIContextMenuConfiguration? {
        guard let raw = elementInfo.linkURL,
              let scheme = raw.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        // Show where the link really goes, not a search engine's redirect.
        let link = LinkDestination.resolve(raw)
        let size = webView.window?.bounds.size ?? webView.bounds.size
        return UIContextMenuConfiguration(identifier: link as NSURL, previewProvider: { [weak self] in
            guard let self, let host = self.host else { return nil }
            let preview = host.webTab(self, previewFor: link)
            return LinkPreviewController(webView: preview.webView,
                                         size: CGSize(width: size.width, height: (size.height * 0.68).rounded()))
        }, actionProvider: { [weak self] _ in
            guard let self else { return nil }
            let open = UIAction(title: "Open", image: UIImage(systemName: "safari")) { [weak self] _ in
                guard let self else { return }
                self.host?.webTab(self, linkAction: .open, url: link)
            }
            let newTab = UIAction(title: self.mode == .private ? "Open in New Private Tab" : "Open in New Tab",
                                  image: UIImage(systemName: "plus.square.on.square")) { [weak self] _ in
                guard let self else { return }
                self.host?.webTab(self, linkAction: .openInNewTab, url: link)
            }
            let background = UIAction(title: "Open in Background", image: UIImage(systemName: "rectangle.stack.badge.plus")) { [weak self] _ in
                guard let self else { return }
                self.host?.webTab(self, linkAction: .background, url: link)
            }
            var actions = [open, newTab, background]
            if self.mode == .normal, DownloadPolicy.durableURL(link) != nil {
                actions.append(UIAction(title: "Download Public File", image: UIImage(systemName: "arrow.down.circle")) { [weak self] _ in
                    guard let self else { return }
                    self.host?.webTab(self, linkAction: .publicFile, url: link)
                })
            }
            if self.host?.existingTab(for: link, from: self) != nil {
                actions.insert(UIAction(title: "Switch to Existing Tab", image: UIImage(systemName: "square.on.square")) { [weak self] _ in
                    guard let self else { return }
                    self.host?.webTab(self, linkAction: .existing, url: link)
                }, at: 1)
            }
            let copy = UIAction(title: "Copy Link", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                guard let self else { return }
                self.host?.webTab(self, linkAction: .copy, url: link)
            }
            let share = UIAction(title: "Share…", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                self?.share(link)
            }
            return UIMenu(children: [UIMenu(options: .displayInline, children: actions),
                                     UIMenu(options: .displayInline, children: [copy, share])])
        })
    }

    /// Tapping the preview opens the link here, as in Safari.
    func webView(_ webView: WKWebView, contextMenuForElement elementInfo: WKContextMenuElementInfo,
                 willCommitWithAnimator animator: UIContextMenuInteractionCommitAnimating) {
        guard let raw = elementInfo.linkURL else { return }
        let link = LinkDestination.resolve(raw)
        animator.preferredCommitStyle = .pop
        animator.addCompletion { [weak self] in
            guard let self else { return }
            self.host?.webTab(self, linkAction: .open, url: link)
        }
    }

    func webView(_ webView: WKWebView, contextMenuDidEndForElement elementInfo: WKContextMenuElementInfo) {
        host?.webTabLinkMenuEnded(self)
    }

    /// The system share sheet for a link, from this page.
    private func share(_ url: URL) {
        guard var top = webView.window?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let link = host?.shields(for: url, mode: mode).cleanLinks == true ? LinkCleaner.clean(url) : url
        let sheet = UIActivityViewController(activityItems: [link], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = webView
        sheet.popoverPresentationController?.sourceRect = CGRect(x: webView.bounds.midX, y: webView.bounds.midY,
                                                                 width: 1, height: 1)
        top.present(sheet, animated: true)
    }

    /// Only reached for windows the user asked for (a tap on a target=_blank
    /// link); automatic popups are refused by WebKit because pages may not
    /// open windows on their own. Opens a new tab in the same mode.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url,
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            if let page = webView.url, host?.blocksPopup(url, from: page, mode: mode) == true {
                stoppedNavigations += 1
                return nil
            }
            host?.webTab(self, wantsNewTabWith: navigationAction.request)
        }
        return nil
    }
}

// MARK: - Scrolling

extension WebTab: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if let origin = pinchOrigin {
            if scrollView.contentOffset != origin { scrollView.setContentOffset(origin, animated: false) }
            return
        }
        let offset = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        defer { lastScrollOffset = offset }
        guard scrollView.isTracking, !scrollView.isZooming else { return }
        let delta = offset - lastScrollOffset
        let next = offset <= 1 ? 0 : min(1, max(0, toolbarProgress + delta / 64))
        if next != toolbarProgress { toolbarProgress = next }
        if next >= 0.75, !isScrollingDown { isScrollingDown = true }
        if next <= 0.25, isScrollingDown { isScrollingDown = false }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !isPinching else { return }
        toolbarProgress = isScrollingDown ? 1 : 0
        if !decelerate { scheduleSnapshot(after: 0.2) }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        scheduleSnapshot(after: 0.2)
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        resetToolbar()
        scheduleSnapshot(after: 0.2)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        scheduleSnapshot(after: 0.2)
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        if isScrollingDown { isScrollingDown = false }
        return true
    }
}

extension WebTab: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pagePinch else { return true }
        let scroll = webView.scrollView
        return !isHidingItems && !refreshControl.isRefreshing &&
            OverviewPinch.accepts(scale: pagePinch.scale, velocity: pagePinch.velocity,
                                  zoom: scroll.zoomScale, minimum: scroll.minimumZoomScale)
    }

    // Only native zoom waits for the direction decision. Ordinary pans can
    // start immediately, including a one-finger drag that becomes a pinch.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        recognizer === pagePinch && other === webView.scrollView.pinchGestureRecognizer
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        recognizer === pagePinch && other === webView.scrollView.panGestureRecognizer
    }
}

/// Avoids the retain cycle WKUserContentController creates with its handlers.
@MainActor
final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WebTab?

    nonisolated override init() {
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame else { return }
        if message.name == PageScripts.passkeyMessage {
            if let target { target.host?.webTabPasskeyFailed(target) }
        } else if message.name == PageScripts.nativeCanvasMessage {
            target?.receiveNativeCanvas(message.body)
        } else if message.name == PageTools.hideMessage {
            target?.hideItem(message.body, origin: message.frameInfo.securityOrigin)
        } else {
            target?.receivedResources(message.body)
        }
    }
}

struct ReaderArticle: Codable, Equatable {
    var title: String
    var byline: String?
    var siteName: String?
    var html: String
    var text: String
}

/// Runs WebKit's KVO callbacks on the main actor. They normally arrive on
/// the main thread; if one ever doesn't, it's queued there instead of
/// stopping the app (MainActor.assumeIsolated traps off the main thread).
func onMain(_ work: @escaping @MainActor () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated { work() }
    } else {
        DispatchQueue.main.async { work() }
    }
}

/// What the link menu's actions ask for.
enum LinkAction {
    case open, openInNewTab, background, existing, publicFile, copy
}

/// Quick Peek inside the system link menu: the linked page, live.
final class LinkPreviewController: UIViewController {
    private let webView: WKWebView

    init(webView: WKWebView, size: CGSize) {
        self.webView = webView
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = size
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let container = UIView()
        container.backgroundColor = .systemBackground
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
        view = container
    }
}

/// The real destination of a tracking or redirect link (Google's /url and
/// /goto, YouTube's /redirect, Facebook's l.php, DuckDuckGo's /l/), so
/// Quick Peek, Copy Link and Share use the site itself.
enum LinkDestination {
    static func resolve(_ url: URL) -> URL {
        guard let host = url.host?.lowercased(),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return url }
        let path = url.path
        let keys: [String]
        if host.hasPrefix("google.") || host.contains(".google."), path == "/url" || path == "/goto" {
            keys = ["url", "q"]
        } else if host.hasSuffix("youtube.com"), path == "/redirect" {
            keys = ["q"]
        } else if host == "l.facebook.com" || host == "lm.facebook.com", path == "/l.php" {
            keys = ["u"]
        } else if host.hasSuffix("duckduckgo.com"), path == "/l/" || path == "/l" {
            keys = ["uddg"]
        } else {
            return url
        }
        for key in keys {
            if let value = items.first(where: { $0.name == key })?.value,
               let target = URL(string: value),
               let scheme = target.scheme?.lowercased(), ["http", "https"].contains(scheme), target.host != nil {
                return target
            }
        }
        return url
    }
}

/// HTTPS-only mode: which addresses to try securely, and which failures
/// mean a site has no working secure version.
enum HTTPSOnly {
    /// Plain-HTTP hosts the person chose to open anyway (this launch only).
    @MainActor static var allowedInsecureHosts = Set<String>()

    /// The https version of an http address, or nil to load it as it is
    /// (already secure, allowed, or a local address).
    @MainActor static func upgrade(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "http", let host = url.host?.lowercased(),
              !allowedInsecureHosts.contains(host), !isLocal(host),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = "https"
        if components.port == 80 { components.port = nil }
        return components.url
    }

    static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") || !host.contains(".") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 10 || parts[0] == 127 || (parts[0] == 192 && parts[1] == 168)
            || (parts[0] == 172 && (16...31).contains(parts[1])) || (parts[0] == 169 && parts[1] == 254)
    }

    static func isSecureConnectionFailure(_ error: Error) -> Bool {
        let error = error as NSError
        guard error.domain == NSURLErrorDomain else { return false }
        return [NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate,
                NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
                NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected,
                NSURLErrorCannotConnectToHost, NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost,
                NSURLErrorCannotFindHost, NSURLErrorBadServerResponse].contains(error.code)
    }
}
