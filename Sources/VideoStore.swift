import Foundation

/// Finds each camera's NDI video and keeps it running while the advanced view is showing.
/// Everything except the search itself runs on the main queue.
final class VideoStore: ObservableObject {
    @Published private(set) var sources: [VideoSource] = []
    /// Small pictures, by channel.
    @Published private(set) var previews: [Int: VideoFeed] = [:]
    /// The full-quality picture of the selected camera.
    @Published private(set) var main: VideoFeed?
    /// Channels whose small picture is arriving.
    @Published private(set) var live: Set<Int> = []
    @Published private(set) var isMainLive = false

    /// False when no NDI library is installed.
    var isAvailable: Bool { library != nil }

    private lazy var library = NDILibrary.shared
    private var channels: [ChannelConfig] = []
    private var selected = 0
    private var searching = false
    private var showing = false
    /// The settings that each preview was started with.
    private var previewChannels: [Int: ChannelConfig] = [:]
    private var mainChannel: ChannelConfig?

    private let searchQueue = DispatchQueue(label: "NDI search")
    // Used only on searchQueue.
    private var finder: NDILibrary.Instance?
    private var finderAddresses: [String] = []
    private var finderStarted = Date.distantPast
    private var searchNumber = 0

    /// `searching` keeps the list of sources up to date; `showing` also receives video.
    func update(channels: [ChannelConfig], selected: Int, searching: Bool, showing: Bool) {
        self.channels = channels
        self.selected = selected
        self.showing = showing
        if searching != self.searching {
            self.searching = searching
            searching ? startSearching() : stopSearching()
        }
        matchFeeds()
    }

    /// The source chosen in Camera Setup, or else the one at the camera's IP address.
    func source(for channel: ChannelConfig) -> VideoSource? {
        if !channel.videoName.isEmpty { return sources.first { $0.name == channel.videoName } }
        guard channel.isSetUp else { return nil }
        return sources.first { $0.host == channel.host }
    }

    // MARK: Receiving

    private func matchFeeds() {
        guard showing, let library = library else {
            previews.values.forEach { $0.stop() }
            main?.stop()
            if !previews.isEmpty { previews = [:] }
            if main != nil { main = nil }
            if !live.isEmpty { live = [] }
            if isMainLive { isMainLive = false }
            previewChannels = [:]
            mainChannel = nil
            return
        }

        for (index, channel) in channels.enumerated() {
            let found = source(for: channel)
            // A camera that drops out of the list for a moment keeps its feed, which reconnects by itself.
            if let feed = previews[index], previewChannels[index] == channel, found == nil || found == feed.source { continue }
            previews[index]?.stop()
            previews[index] = nil
            live.remove(index)
            guard let source = found else { continue }
            let feed = VideoFeed(source: source, fullQuality: false, library: library)
            feed.onLive = { [weak self] isLive in
                if isLive { self?.live.insert(index) } else { self?.live.remove(index) }
            }
            previews[index] = feed
            previewChannels[index] = channel
            feed.start()
        }

        guard channels.indices.contains(selected) else { return }
        let channel = channels[selected]
        let found = source(for: channel)
        if let feed = main, mainChannel == channel, found == nil || found == feed.source { return }
        main?.stop()
        if isMainLive { isMainLive = false }
        mainChannel = channel
        main = found.map { VideoFeed(source: $0, fullQuality: true, library: library) }
        main?.onLive = { [weak self] isLive in self?.isMainLive = isLive }
        main?.start()
    }

    // MARK: Searching

    private func startSearching() {
        guard let library = library else { return }
        searchQueue.async {
            self.searchNumber += 1
            self.search(library, number: self.searchNumber)
        }
    }

    private func stopSearching() {
        guard let library = library else { return }
        searchQueue.async {
            self.searchNumber += 1
            if let finder = self.finder { library.destroyFinder(finder) }
            self.finder = nil
        }
    }

    /// Looks once a second, on searchQueue, until the search is stopped.
    private func search(_ library: NDILibrary, number: Int) {
        guard number == searchNumber else { return }
        let (addresses, isMissingOne) = DispatchQueue.main.sync {
            (channels.filter(\.isSetUp).map(\.host),
             channels.contains { $0.hasVideo && source(for: $0) == nil })
        }

        // Start over when the cameras change. Also start over now and then while a camera is
        // missing, because the library only notices networks that the Mac was on at the start.
        let isStale = isMissingOne && Date().timeIntervalSince(finderStarted) > 15
        if finder == nil || addresses != finderAddresses || isStale {
            if let finder = finder {
                library.destroyFinder(finder)
                library.restartIfIdle()
            }
            finder = library.makeFinder(addresses: addresses)
            finderAddresses = addresses
            finderStarted = Date()
        }

        if let finder = finder {
            let found = library.sources(finder)
            // A new search takes a few seconds to fill up, so until then keep what the last one found.
            let isComplete = Date().timeIntervalSince(finderStarted) > 5
            DispatchQueue.main.async { self.report(found, isComplete: isComplete) }
        }
        searchQueue.asyncAfter(deadline: .now() + 1) { self.search(library, number: number) }
    }

    private func report(_ found: [VideoSource], isComplete: Bool) {
        let names = Set(found.map(\.name))
        let kept = isComplete ? [] : sources.filter { !names.contains($0.name) }
        let list = (found + kept).sorted { $0.name < $1.name }
        guard list != sources else { return }
        sources = list
        matchFeeds()
    }
}
