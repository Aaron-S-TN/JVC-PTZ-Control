import AVFoundation
import SwiftUI

/// The advanced view's pictures: the selected camera, with the others beside it.
struct VideoWall: View {
    @EnvironmentObject private var store: ControllerStore
    @EnvironmentObject private var video: VideoStore

    private static let gap: CGFloat = 8
    private static let shape: CGFloat = 16 / 9

    private var others: [Int] {
        store.channels.indices.filter { $0 != store.selected && store.channels[$0].hasVideo }
    }

    private var columns: Int { others.isEmpty ? 0 : (others.count <= 2 ? 1 : 2) }

    var body: some View {
        GeometryReader { area in
            let height = pictureHeight(area.size)
            let small = (height - VideoWall.gap) / 2
            HStack(spacing: VideoWall.gap) {
                picture(store.selected, isMain: true)
                    .frame(width: height * VideoWall.shape, height: height)
                if columns > 0 {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(small * VideoWall.shape), spacing: VideoWall.gap),
                                             count: columns),
                              spacing: VideoWall.gap) {
                        ForEach(others, id: \.self) { index in
                            Button { store.select(index) } label: { picture(index, isMain: false) }
                                .buttonStyle(.plain)
                                .frame(width: small * VideoWall.shape, height: small)
                                .help("Select CAM\(index + 1)")
                        }
                    }
                    .fixedSize()
                    .frame(height: height, alignment: .top)
                }
            }
            .frame(width: area.size.width, height: area.size.height)
        }
        .frame(minWidth: 942, maxWidth: .infinity, minHeight: 216, idealHeight: columns == 2 ? 262 : 350, maxHeight: .infinity)
    }

    /// The tallest main picture that still leaves room for the small ones beside it.
    private func pictureHeight(_ area: CGSize) -> CGFloat {
        let gap = VideoWall.gap, shape = VideoWall.shape
        let count = CGFloat(columns)
        // width = shape * h + count * (gap + shape * (h - gap) / 2)
        let fromWidth = (area.width - count * gap * (1 - shape / 2)) / (shape * (1 + count / 2))
        return max(min(area.height, fromWidth).rounded(.down), 40)
    }

    private func picture(_ index: Int, isMain: Bool) -> some View {
        let channel = store.channels[index]
        let hasPreview = video.live.contains(index)
        let hasMain = isMain && video.isMainLive
        // A picture that has stopped arriving is hidden, so a frozen one can't pass for live.
        return ZStack {
            Color.black
            if !hasPreview && !hasMain { message(index, isMain: isMain) }
            VideoPicture(feed: video.previews[index]).opacity(hasPreview ? 1 : 0)
            // The small picture fills in until the full-quality one arrives.
            if isMain { VideoPicture(feed: video.main).opacity(hasMain ? 1 : 0) }
        }
        .overlay(alignment: .bottomLeading) {
            HStack(spacing: 5) {
                Text("CAM\(index + 1)" + (channel.name.isEmpty ? "" : "  \(channel.name)"))
                    .font(.system(size: isMain ? 13 : 11, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.6)))
                TallyTag(camera: index)
            }
            .padding(6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isMain ? PanelColor.lit : PanelColor.edge, lineWidth: isMain ? 2 : 1))
        .modifier(TallyOutline(camera: index, radius: 6))
        .contentShape(Rectangle())
        .accessibilityElement()
        .accessibilityLabel("CAM\(index + 1) \(channel.name) video")
    }

    private func message(_ index: Int, isMain: Bool) -> some View {
        VStack(spacing: 6) {
            Text(messageText(index))
                .font(.system(size: isMain ? 14 : 11))
                .multilineTextAlignment(.center)
            if isMain && !video.isAvailable {
                Link("Get NDI Tools", destination: URL(string: "https://ndi.video/tools/")!)
            }
        }
        .foregroundColor(PanelColor.label)
        .padding(12)
    }

    private func messageText(_ index: Int) -> String {
        let channel = store.channels[index]
        if !video.isAvailable { return "Install NDI Tools on this Mac to see live video." }
        if !channel.hasVideo { return "Not set up" }
        if video.previews[index] != nil { return "Waiting for video\u{2026}" }
        return "Looking for NDI video from \(channel.videoName.isEmpty ? channel.host : channel.videoName)\u{2026}"
    }
}

/// Shows a feed's pictures.
private struct VideoPicture: NSViewRepresentable {
    let feed: VideoFeed?

    func makeNSView(context: Context) -> PictureView { PictureView() }
    func updateNSView(_ view: PictureView, context: Context) { view.feed = feed }
    static func dismantleNSView(_ view: PictureView, coordinator: ()) { view.feed = nil }
}

private final class PictureView: NSView {
    private let picture = AVSampleBufferDisplayLayer()

    var feed: VideoFeed? {
        didSet {
            guard feed !== oldValue else { return }
            oldValue?.remove(picture)
            picture.flushAndRemoveImage()
            feed?.add(picture)
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        picture.videoGravity = .resizeAspect
        layer?.addSublayer(picture)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        CATransaction.commit()
    }

    /// Clicks go to the button around the picture.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
