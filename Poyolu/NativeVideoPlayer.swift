import AVFoundation
import AVKit
import OSLog
import PoyoluCore
import SwiftUI
import WebKit

struct NativeVideoOffer: Identifiable {
    struct Media: Decodable {
        let url: URL
        let title: String
        let position: Double
        let paused: Bool
        let downloadable: Bool
    }

    let id = UUID()
    let media: Media
    let kind: VideoSources.Kind
    let tab: WebTab
    let page: URL?
    let revision: UInt64

    @MainActor
    static func detect(in tab: WebTab) async -> NativeVideoOffer? {
        // No native networking outside ordinary WebKit tabs. In particular,
        // Private media keeps the original isolated store and player.
        guard tab.mode == .normal else { return nil }
        let revision = tab.readerNavigationRevision
        let page = tab.url
        guard let json = try? await tab.webView.evaluateJavaScript(
            PageTools.nativeVideo, in: nil, contentWorld: world) as? String,
              let data = json.data(using: .utf8),
              let media = try? JSONDecoder().decode(Media.self, from: data),
              let kind = NativeVideoPolicy.source(media.url),
              tab.url == page, tab.readerNavigationRevision == revision else { return nil }
        return NativeVideoOffer(media: media, kind: kind, tab: tab, page: page, revision: revision)
    }

    @MainActor static let world = WKContentWorld.world(name: "PoyoluNativeVideo")

    @MainActor
    func isCurrent(in model: BrowserModel) -> Bool {
        model.selectedMode == .normal && model.selectedWebTab === tab &&
            tab.url == page && tab.readerNavigationRevision == revision
    }

    @MainActor
    func pauseOriginal() async -> Double? {
        guard tab.url == page, tab.readerNavigationRevision == revision else { return nil }
        // Compare the resolved URL in the isolated world. Only pause the
        // exact selected media, never other videos or the whole document.
        let result = try? await tab.webView.callAsyncJavaScript("""
            const video = [...document.querySelectorAll('video')].slice(0, 32)
              .find(v => (v.currentSrc || v.src) === source && !v.mediaKeys && !v.srcObject);
            if (!video) return null;
            video.pause();
            return Number.isFinite(video.currentTime) ? video.currentTime : 0;
            """, arguments: ["source": media.url.absoluteString], in: nil, contentWorld: Self.world)
        return result as? Double
    }

    @MainActor
    func restorePosition(_ seconds: Double) async {
        guard seconds.isFinite, seconds >= 0,
              tab.url == page, tab.readerNavigationRevision == revision else { return }
        _ = try? await tab.webView.callAsyncJavaScript("""
            const video = [...document.querySelectorAll('video')].slice(0, 32)
              .find(v => (v.currentSrc || v.src) === source && !v.mediaKeys && !v.srcObject);
            if (video && Number.isFinite(video.duration)) {
              video.currentTime = Math.min(seconds, video.duration);
            }
            """, arguments: ["source": media.url.absoluteString, "seconds": seconds],
            in: nil, contentWorld: Self.world)
    }
}

@MainActor
private struct NativePlayerController: UIViewControllerRepresentable {
    let player: AVPlayer
    let autoPiP: Bool

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = autoPiP
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = false
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        controller.canStartPictureInPictureAutomaticallyFromInline = autoPiP
    }
}

/// AVKit owns playback, accessibility, transport controls, subtitles,
/// speed, route selection and PiP. The small Poyolu toolbar uses the same
/// shared glass/contrast preferences as the browser.
@MainActor
struct NativeVideoPlayer: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.poyoluLowPower) private var saving
    let offer: NativeVideoOffer

    @State private var player = AVPlayer()
    @State private var qualities: [NativeVideoPolicy.Quality] = []
    @State private var selectedHeight: Int?
    @State private var ready = false
    @State private var error: String?
    @State private var downloading = false
    @State private var downloadStatus: String?
    @State private var playlist: String?
    @State private var didPauseOriginal = false
    @State private var isOpen = false
    @State private var downloadTask: Task<Void, Never>?
    private static let logger = Logger(subsystem: "com.pogopocoyo.Poyolu", category: "NativeVideo")

    var body: some View {
        VStack(spacing: PoyoluSpacing.caption) {
            header
            ZStack {
                Color.black
                if ready {
                    NativePlayerController(player: player, autoPiP: model.autoPictureInPicture)
                } else if let error {
                    VStack(spacing: 16) {
                        Image(systemName: "play.slash").font(.title)
                        Text(error).multilineTextAlignment(.center)
                        Button("Return to website") { close() }
                            .buttonStyle(.borderedProminent)
                            .frame(minHeight: PoyoluSpacing.touch)
                    }
                    .padding(24)
                } else {
                    ProgressView("Opening video…")
                }
            }
            if let downloadStatus {
                Text(downloadStatus).font(.footnote)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, PoyoluSpacing.screen)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .task {
            isOpen = true
            await prepare()
        }
        .onChange(of: model.selectedTab?.id) { _, _ in
            if !offer.isCurrent(in: model) { close() }
        }
        .onDisappear {
            isOpen = false
            downloadTask?.cancel()
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            SpotCircleButton(symbol: "chevron.backward", label: "Return to website") { close() }
            Text(offer.media.title.isEmpty ? "Video" : offer.media.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !qualities.isEmpty {
                Menu {
                    Button { select(nil) } label: {
                        if selectedHeight == nil { Label("Auto", systemImage: "checkmark") }
                        else { Text("Auto") }
                    }
                    ForEach(qualities) { quality in
                        Button { select(quality) } label: {
                            let name = "Up to \(quality.height)p"
                            if selectedHeight == quality.height { Label(name, systemImage: "checkmark") }
                            else { Text(name) }
                        }
                    }
                } label: {
                    Text(selectedHeight.map { "\($0)p" } ?? "Auto")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: PoyoluSpacing.touch)
                        .spotGlass(Capsule())
                }
                .accessibilityLabel("Video quality")
                .accessibilityValue(selectedHeight.map { "Up to \($0)p" } ?? "Automatic")
            }
            if ready && offer.media.downloadable {
                SpotCircleButton(symbol: "arrow.down", label: "Download video") {
                    guard !downloading else { return }
                    downloadTask = Task { await download() }
                }
                .disabled(downloading)
            }
        }
        .padding(.horizontal, PoyoluSpacing.screen)
    }

    private func prepare() async {
        let start = ContinuousClock().now
        if offer.kind == .stream {
            guard let text = await BrowserModel.fetchPublicPlaylist(offer.media.url),
                  NativeVideoPolicy.isClearPlaylist(text) else {
                if isOpen && !Task.isCancelled { error = "This stream needs the website's player." }
                return
            }
            guard isOpen, !Task.isCancelled, offer.isCurrent(in: model) else { return }
            playlist = text
            qualities = NativeVideoPolicy.qualities(HLSPlaylist.variants(in: text, base: offer.media.url))
        }
        // Explicitly supply no cookies or website credentials; never copy
        // the profile's cookie jar. One asset and one item for the session.
        let asset = AVURLAsset(url: offer.media.url, options: [AVURLAssetHTTPCookiesKey: [HTTPCookie]()])
        do {
            let (playable, protected) = try await asset.load(.isPlayable, .hasProtectedContent)
            guard isOpen, !Task.isCancelled, offer.isCurrent(in: model) else { return }
            guard playable, !protected else { error = "Use this site's original player."; return }
            let item = AVPlayerItem(asset: asset)
            player.replaceCurrentItem(with: item)
            player.allowsExternalPlayback = true
            player.automaticallyWaitsToMinimizeStalling = true
            // Adaptive buffering until a user selects a cap. Never preload
            // idle/background tabs or request a second rendition.
            item.preferredForwardBufferDuration = 0
            let position = await offer.pauseOriginal()
            guard isOpen, !Task.isCancelled, offer.isCurrent(in: model) else {
                player.replaceCurrentItem(with: nil)
                return
            }
            guard let position else {
                player.replaceCurrentItem(with: nil)
                error = "The website video has changed."
                return
            }
            didPauseOriginal = true
            if position > 0, let duration = try? await asset.load(.duration),
               duration.seconds.isFinite, duration.seconds > 0 {
                _ = await player.seek(to: CMTime(seconds: min(position, max(0, duration.seconds - 0.1)), preferredTimescale: 600))
            }
            guard isOpen, !Task.isCancelled else { return }
            ready = true
            // An explicit user action can start as soon as AVFoundation
            // has media to render; retain normal stall recovery and auto
            // adaptation, and use conservative buffering in Low Power Mode.
            if saving { player.play() }
            else { player.playImmediately(atRate: 1) }
            // A bounded observation of the actual transition to playing;
            // it measures startup, not first rendered frame or bandwidth.
            for _ in 0..<150 {
                guard isOpen, !Task.isCancelled else { return }
                if player.timeControlStatus == .playing {
                    Self.logger.info("Native video time to playing: \(String(describing: start.duration(to: ContinuousClock().now)), privacy: .public)")
                    return
                }
                if item.status == .failed {
                    player.pause()
                    ready = false
                    error = "Playback couldn't start. Return to the website."
                    return
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            if isOpen && player.timeControlStatus != .playing && player.currentItem?.status != .readyToPlay {
                player.pause()
                ready = false
                error = "Playback is taking too long. Return to the website."
            }
        } catch {
            if isOpen && !Task.isCancelled { self.error = "This video couldn't be opened in the native player." }
        }
    }

    private func select(_ quality: NativeVideoPolicy.Quality?) {
        guard let item = player.currentItem else { return }
        selectedHeight = quality?.height
        item.preferredMaximumResolution = quality.map {
            CGSize(width: CGFloat($0.width), height: CGFloat($0.height))
        } ?? .zero
        item.preferredPeakBitRate = quality.map { Double($0.bandwidth) } ?? 0
    }

    private func download() async {
        guard ready, isOpen, offer.isCurrent(in: model), offer.media.downloadable,
              !downloading else { return }
        downloading = true
        defer { downloading = false }
        if offer.kind == .file {
            guard let url = DownloadPolicy.durableURL(offer.media.url) else { return }
            model.downloads.publicFile(url)
            downloadStatus = "Added to Downloads"
            return
        }
        guard let playlist, NativeVideoPolicy.isClearPlaylist(playlist) else { return }
        let variants = HLSPlaylist.variants(in: playlist, base: offer.media.url)
        let best = HLSPlaylist.best(variants)
        var mediaPlaylist = playlist
        if HLSPlaylist.isMaster(playlist) {
            guard let best, NativeVideoPolicy.source(best.url) == .stream,
                  let clear = await BrowserModel.fetchPublicPlaylist(best.url),
                  NativeVideoPolicy.isClearPlaylist(clear) else {
                downloadStatus = "This stream can't be saved."
                return
            }
            mediaPlaylist = clear
        }
        guard isOpen, !Task.isCancelled, offer.isCurrent(in: model) else { return }
        guard mediaPlaylist.contains("#EXT-X-ENDLIST") else {
            downloadStatus = "Live streams can't be saved here."
            return
        }
        // Retain the master (and its alternate audio) rather than
        // downloading a video-only rendition. Save highest available.
        model.downloads.startStream(offer.media.url, bitrate: best?.bandwidth ?? 0,
                                    title: offer.media.title, mode: .normal)
        downloadStatus = "Added to Downloads in best available quality"
    }

    private func close() {
        isOpen = false
        downloadTask?.cancel()
        let seconds = player.currentTime().seconds
        player.pause()
        if didPauseOriginal && offer.isCurrent(in: model) {
            Task { await offer.restorePosition(seconds) }
        }
        dismiss()
    }
}
