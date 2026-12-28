import Foundation

/// The NDI library that's already on this Mac. NDI Tools puts it there.
final class NDILibrary {
    typealias Instance = UnsafeMutableRawPointer

    /// nil when no usable NDI library is installed.
    static let shared: NDILibrary? = {
        for path in candidates {
            if let library = NDILibrary(path: path) { return library }
        }
        return nil
    }()

    private static let candidates = [
        "/usr/local/lib/libndi.dylib",
        "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib",
        "/Applications/NDI Scan Converter.app/Contents/Frameworks/libndi.dylib",
        "/Applications/NDI Router.app/Contents/Frameworks/NTFramework.framework/Versions/A/Frameworks/libndi.dylib",
    ]

    let path: String

    private let initialize: @convention(c) () -> Bool
    private let destroy: @convention(c) () -> Void
    private let finderCreate: @convention(c) (UnsafePointer<NDIFinderSettings>?) -> Instance?
    private let finderDestroy: @convention(c) (Instance?) -> Void
    private let finderSources: @convention(c) (Instance?, UnsafeMutablePointer<UInt32>?) -> UnsafePointer<NDISourceInfo>?
    private let receiverCreate: @convention(c) (UnsafePointer<NDIReceiverSettings>?) -> Instance?
    private let receiverDestroy: @convention(c) (Instance?) -> Void
    private let receiverCapture: @convention(c) (Instance?, UnsafeMutablePointer<NDIVideoFrame>?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt32) -> Int32
    private let receiverFreeVideo: @convention(c) (Instance?, UnsafePointer<NDIVideoFrame>?) -> Void

    private let lock = NSLock()
    private var receiverCount = 0

    private init?(path: String) {
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return nil }
        func function<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        guard let initialize = function("NDIlib_initialize", (@convention(c) () -> Bool).self),
              let destroy = function("NDIlib_destroy", (@convention(c) () -> Void).self),
              let finderCreate = function("NDIlib_find_create_v2", (@convention(c) (UnsafePointer<NDIFinderSettings>?) -> Instance?).self),
              let finderDestroy = function("NDIlib_find_destroy", (@convention(c) (Instance?) -> Void).self),
              let finderSources = function("NDIlib_find_get_current_sources", (@convention(c) (Instance?, UnsafeMutablePointer<UInt32>?) -> UnsafePointer<NDISourceInfo>?).self),
              let receiverCreate = function("NDIlib_recv_create_v3", (@convention(c) (UnsafePointer<NDIReceiverSettings>?) -> Instance?).self),
              let receiverDestroy = function("NDIlib_recv_destroy", (@convention(c) (Instance?) -> Void).self),
              let receiverCapture = function("NDIlib_recv_capture_v3", (@convention(c) (Instance?, UnsafeMutablePointer<NDIVideoFrame>?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt32) -> Int32).self),
              let receiverFreeVideo = function("NDIlib_recv_free_video_v2", (@convention(c) (Instance?, UnsafePointer<NDIVideoFrame>?) -> Void).self),
              initialize()
        else {
            dlclose(handle)
            return nil
        }
        self.path = path
        self.initialize = initialize
        self.destroy = destroy
        self.finderCreate = finderCreate
        self.finderDestroy = finderDestroy
        self.finderSources = finderSources
        self.receiverCreate = receiverCreate
        self.receiverDestroy = receiverDestroy
        self.receiverCapture = receiverCapture
        self.receiverFreeVideo = receiverFreeVideo
    }

    /// Makes the library look at the Mac's network connections again, unless video is being
    /// received. Destroy the finder first.
    func restartIfIdle() {
        lock.lock()
        defer { lock.unlock() }
        guard receiverCount == 0 else { return }
        destroy()
        _ = initialize()
    }

    // MARK: Finding cameras

    /// `addresses` are cameras to ask directly, as well as listening for ones that announce themselves.
    func makeFinder(addresses: [String]) -> Instance? {
        addresses.joined(separator: ",").withCString { extra in
            var settings = NDIFinderSettings(showLocalSources: true, groups: nil,
                                             extraAddresses: addresses.isEmpty ? nil : extra)
            return finderCreate(&settings)
        }
    }

    func destroyFinder(_ finder: Instance) { finderDestroy(finder) }

    func sources(_ finder: Instance) -> [VideoSource] {
        var count: UInt32 = 0
        guard let list = finderSources(finder, &count) else { return [] }
        // The library lists a camera twice if it was asked directly and also announced itself.
        var names: Set<String> = []
        return (0..<Int(count)).compactMap { index in
            guard let name = list[index].name.map({ String(cString: $0) }), names.insert(name).inserted else { return nil }
            return VideoSource(name: name, address: list[index].address.map { String(cString: $0) } ?? "")
        }
    }

    // MARK: Receiving video

    func makeReceiver(_ source: VideoSource, fullQuality: Bool) -> Instance? {
        lock.lock()
        defer { lock.unlock() }
        let receiver: Instance? = source.name.withCString { name in
            source.address.withCString { address in
                "JVC-PTZ-Control".withCString { ownName in
                    var settings = NDIReceiverSettings(
                        source: NDISourceInfo(name: name, address: source.address.isEmpty ? nil : address),
                        colorFormat: 1,  // UYVY, or BGRA for pictures with transparency
                        bandwidth: fullQuality ? 100 : 0,
                        allowFields: false,
                        receiverName: ownName)
                    return receiverCreate(&settings)
                }
            }
        }
        if receiver != nil { receiverCount += 1 }
        return receiver
    }

    func destroyReceiver(_ receiver: Instance) {
        receiverDestroy(receiver)
        lock.lock()
        receiverCount -= 1
        lock.unlock()
    }

    /// Waits up to `timeout` milliseconds for a picture, and hands it to `use` before freeing it.
    /// Returns false if none came.
    func receive(_ receiver: Instance, timeout: UInt32, use: (NDIVideoFrame) -> Void) -> Bool {
        var frame = NDIVideoFrame()
        guard receiverCapture(receiver, &frame, nil, nil, timeout) == 1 else { return false }
        use(frame)
        receiverFreeVideo(receiver, &frame)
        return true
    }
}

/// A camera, or anything else, that sends NDI video.
struct VideoSource: Hashable {
    let name: String
    /// Usually an IP address and port, like 192.168.0.11:5961.
    let address: String

    var host: String {
        address.split(whereSeparator: { !($0.isNumber || $0 == ".") })
            .map(String.init)
            .first(where: ChannelConfig.isValidHost) ?? ""
    }
}
