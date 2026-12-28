import AVFoundation

/// Live video from one NDI source, shown in any number of layers.
final class VideoFeed {
    let source: VideoSource
    let fullQuality: Bool
    /// Called on the main queue when pictures start or stop arriving.
    var onLive: ((Bool) -> Void)?

    private let library: NDILibrary
    // Guards everything below, which the receiving thread and the main thread share.
    private let lock = NSLock()
    private var running = false
    private var layers: [AVSampleBufferDisplayLayer] = []
    private var latest: CMSampleBuffer?
    private var frames = 0
    private var size = CGSize.zero

    // Used only on the receiving thread.
    private var pool: CVPixelBufferPool?
    private var poolFormat: (width: Int, height: Int, type: OSType) = (0, 0, 0)

    init(source: VideoSource, fullQuality: Bool, library: NDILibrary) {
        self.source = source
        self.fullQuality = fullQuality
        self.library = library
    }

    /// Pictures received so far, and the size of the last one.
    var progress: (frames: Int, size: CGSize) {
        lock.lock()
        defer { lock.unlock() }
        return (frames, size)
    }

    func start() {
        lock.lock()
        running = true
        lock.unlock()
        // The thread keeps the feed alive until `stop`.
        let thread = Thread { self.run() }
        thread.name = "NDI \(source.name)"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() {
        onLive = nil
        lock.lock()
        running = false
        layers = []
        latest = nil
        lock.unlock()
    }

    func add(_ layer: AVSampleBufferDisplayLayer) {
        lock.lock()
        defer { lock.unlock() }
        layers.append(layer)
        if let latest = latest { layer.enqueue(latest) }
    }

    func remove(_ layer: AVSampleBufferDisplayLayer) {
        lock.lock()
        defer { lock.unlock() }
        layers.removeAll { $0 === layer }
    }

    private var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    private func run() {
        guard let receiver = library.makeReceiver(source, fullQuality: fullQuality) else { return }
        var isLive = false
        var lastFrame = Date()
        while isRunning {
            let received = autoreleasepool {
                library.receive(receiver, timeout: 250) { frame in
                    if let sample = makeSample(frame) { show(sample, frame) }
                }
            }
            if received { lastFrame = Date() }
            let live = received || (isLive && Date().timeIntervalSince(lastFrame) < 2)
            if live != isLive {
                isLive = live
                DispatchQueue.main.async { self.onLive?(live) }
            }
        }
        library.destroyReceiver(receiver)
    }

    private func show(_ sample: CMSampleBuffer, _ frame: NDIVideoFrame) {
        lock.lock()
        defer { lock.unlock() }
        guard running else { return }
        latest = sample
        frames += 1
        size = CGSize(width: Int(frame.width), height: Int(frame.height))
        for layer in layers {
            if layer.status == .failed { layer.flush() }
            layer.enqueue(sample)
        }
    }

    private static func code(_ text: String) -> UInt32 {
        text.utf8.reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }
    private static let uyvy = code("UYVY")
    private static let bgra = code("BGRA")
    private static let bgrx = code("BGRX")

    /// Copies the picture, since the library reuses its memory, and marks it to be shown at once.
    private func makeSample(_ frame: NDIVideoFrame) -> CMSampleBuffer? {
        let width = Int(frame.width), height = Int(frame.height)
        let type: OSType
        let bytesPerPixel: Int
        switch frame.pixelFormat {
        case VideoFeed.uyvy:
            type = kCVPixelFormatType_422YpCbCr8
            bytesPerPixel = 2
        case VideoFeed.bgra, VideoFeed.bgrx:
            type = kCVPixelFormatType_32BGRA
            bytesPerPixel = 4
        default:
            return nil
        }
        guard width > 0, height > 0, let source = frame.data,
              let buffer = makeBuffer(width: width, height: height, type: type) else { return nil }

        let sourceRow = frame.bytesPerRow > 0 ? Int(frame.bytesPerRow) : width * bytesPerPixel
        CVPixelBufferLockBaseAddress(buffer, [])
        if let target = CVPixelBufferGetBaseAddress(buffer) {
            let targetRow = CVPixelBufferGetBytesPerRow(buffer)
            let length = min(sourceRow, targetRow, width * bytesPerPixel)
            for row in 0..<height {
                memcpy(target + row * targetRow, source + row * sourceRow, length)
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        // NDI uses the older color standard for standard-definition pictures only. The small pictures
        // keep the colors of the HD ones that they're made from.
        let isHD = !fullQuality || width > 720 || height > 576
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey,
                              isHD ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4,
                              .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format = format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        if let sample = sample,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately as String] = true
        }
        return sample
    }

    private func makeBuffer(width: Int, height: Int, type: OSType) -> CVPixelBuffer? {
        if pool == nil || poolFormat != (width, height, type) {
            pool = nil
            let attributes: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: type,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
            poolFormat = (width, height, type)
        }
        guard let pool = pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }
}
