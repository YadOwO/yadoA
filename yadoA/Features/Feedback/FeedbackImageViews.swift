import QuickLook
import SwiftUI

/// 气泡旁的图片从哪里来。
enum FeedbackImageSource: Identifiable, Equatable {
    /// 已保存的消息里的图片，字节要从服务端取。
    case saved(FeedbackImage)

    /// 还没发出去的图片，字节就在手上。
    case local(FeedbackImageUpload)

    /// 图片 ID。
    var id: UUID {
        switch self {
        case let .saved(image): image.id
        case let .local(image): image.id
        }
    }

    /// 高是宽的几倍。
    var heightRatio: CGFloat {
        switch self {
        case let .saved(image): CGFloat(image.height) / CGFloat(max(image.width, 1))
        case let .local(image): CGFloat(image.height) / CGFloat(max(image.width, 1))
        }
    }
}

/// 一条消息里的图片：一张时按原比例显示，多张时两张一排的方格；点开看大图。
struct FeedbackImageGrid: View {
    /// 图片，按显示顺序。
    let images: [FeedbackImageSource]

    /// 靠哪边对齐：自己发的靠右。
    let alignment: HorizontalAlignment

    /// 图片字节从这里取。
    let conversation: FeedbackConversation

    /// 只有一张时的宽度。
    private static let singleWidth: CGFloat = 160

    /// 只有一张时最高多高，长截图只露出上面一截。
    private static let singleMaxHeight: CGFloat = 260

    /// 多张时每格的边长。
    private static let cellSide: CGFloat = 104

    var body: some View {
        if images.count == 1, let image = images.first {
            let height = min(max(Self.singleWidth * image.heightRatio, 60), Self.singleMaxHeight)
            FeedbackImageThumbnail(source: image, size: CGSize(width: Self.singleWidth, height: height), conversation: conversation)
        } else {
            VStack(alignment: alignment, spacing: 6) {
                ForEach(rows, id: \.first?.id) { row in
                    HStack(spacing: 6) {
                        ForEach(row) { image in
                            FeedbackImageThumbnail(
                                source: image,
                                size: CGSize(width: Self.cellSide, height: Self.cellSide),
                                conversation: conversation
                            )
                        }
                    }
                }
            }
        }
    }

    /// 两张一排。
    private var rows: [[FeedbackImageSource]] {
        stride(from: 0, to: images.count, by: 2).map { start in
            Array(images[start..<min(start + 2, images.count)])
        }
    }
}

/// 一张缩略图：尺寸事先定好，图片取回来时对话不会跳动；没取到可以点一下重试，过期的写明。
private struct FeedbackImageThumbnail: View {
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale

    /// 要显示的图片。
    let source: FeedbackImageSource

    /// 占多大。
    let size: CGSize

    /// 图片字节从这里取。
    let conversation: FeedbackConversation

    /// 显示到哪一步。
    private enum Phase {
        case loading
        case loaded(UIImage)
        case failed
        case expired
    }

    /// 当前状态。
    @State private var phase: Phase = .loading

    /// 点重试时加一，重新取一次。
    @State private var attempt = 0

    /// 正在看的大图的临时文件；关掉时删除。
    @State private var previewURL: URL?

    /// 重新加载的依据：换了图片或点了重试。
    private struct LoadKey: Equatable {
        let id: UUID
        let attempt: Int
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: tapped) {
            content
                .frame(width: size.width, height: size.height, alignment: .top)
                .background(Color.primary.opacity(0.05))
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.08)) }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!isTappable)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier("feedback-image")
        .task(id: LoadKey(id: source.id, attempt: attempt)) { await load() }
        .quickLookPreview($previewURL)
        .onChange(of: previewURL) { old, new in
            guard let old, new == nil else { return }
            try? FileManager.default.removeItem(at: old)
        }
    }

    /// 各状态的内容。
    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .loaded(image):
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        case .failed:
            placeholder("arrow.clockwise", key: "feedback.image.retry")
        case .expired:
            placeholder("photo", key: "feedback.image.expired")
        }
    }

    /// 没有图片可显示时的图标加一句话。
    private func placeholder(_ symbol: String, key: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
            Text(AccountLocalization.string(key, locale: locale))
                .font(.caption2)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 加载中和已过期的点了没有用。
    private var isTappable: Bool {
        switch phase {
        case .loaded, .failed: true
        case .loading, .expired: false
        }
    }

    /// 读屏内容。
    private var accessibilityText: String {
        let key = switch phase {
        case .loading, .loaded: "feedback.image.label"
        case .failed: "feedback.image.retry"
        case .expired: "feedback.image.expired"
        }
        return AccountLocalization.string(key, locale: locale)
    }

    /// 取到的打开大图，没取到的重试。
    private func tapped() {
        switch phase {
        case .loaded:
            Task { await openPreview() }
        case .failed:
            phase = .loading
            attempt += 1
        case .loading, .expired:
            break
        }
    }

    /// 图片的 JPEG。
    private func jpegData() async throws -> Data {
        switch source {
        case let .saved(image): try await conversation.imageData(for: image.id)
        case let .local(image): image.jpeg
        }
    }

    /// 取图片并在后台缩成显示用的大小，对话里不留整张大图。
    private func load() async {
        if case let .saved(image) = source, image.isExpired {
            phase = .expired
            return
        }
        // 滚出屏幕再滚回来时已经有图，不用再取
        if case .loaded = phase { return }
        do {
            let data = try await jpegData()
            let ratio = source.heightRatio
            // 填满格子需要的宽度：横图以高为准
            let width = max(size.width, size.height / max(ratio, 0.01)) * displayScale
            let target = CGSize(width: width, height: width * ratio)
            guard let image = await UIImage(data: data)?.byPreparingThumbnail(ofSize: target) else {
                phase = .failed
                return
            }
            phase = .loaded(image)
        } catch is CancellationError {
            // 滚出屏幕时任务被取消，回来时会重新执行
        } catch {
            guard !Task.isCancelled else { return }
            phase = error as? FeedbackAPIError == .notFound ? .expired : .failed
        }
    }

    /// 写一份临时文件，用系统的预览打开：可以放大、分享；关掉后删除。
    private func openPreview() async {
        guard let data = try? await jpegData() else {
            phase = .failed
            return
        }
        let url = URL.temporaryDirectory.appending(path: "\(source.id.uuidString).jpg")
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            previewURL = url
        } catch {
            phase = .failed
        }
    }
}

/// 输入栏上方待发送的图片：点角上的叉移除，下面一句说明谁能看、存多久。
struct FeedbackPendingImages: View {
    @Environment(\.locale) private var locale

    /// 压缩好、等着发送的图片。
    @Binding var images: [FeedbackImageUpload]

    /// 是否正在读取和压缩。
    let isPreparing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(images) { image in
                        FeedbackPendingImage(image: image) {
                            images.removeAll { $0.id == image.id }
                        }
                    }
                    if isPreparing {
                        ProgressView()
                            .frame(width: 64, height: 64)
                    }
                }
            }
            .scrollIndicators(.hidden)
            Text(AccountLocalization.string("feedback.image.notice", locale: locale))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 一张待发送的图片。
private struct FeedbackPendingImage: View {
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale

    /// 压缩好的图片。
    let image: FeedbackImageUpload

    /// 点了移除。
    let onRemove: () -> Void

    /// 缩小后的预览。
    @State private var thumbnail: UIImage?

    /// 边长。
    private static let side: CGFloat = 64

    var body: some View {
        ZStack {
            Color.primary.opacity(0.05)
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, Color.black.opacity(0.6))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AccountLocalization.string("voice.chat.image.remove", locale: locale))
            .accessibilityIdentifier("feedback-image-remove")
        }
        .task {
            let width = CGFloat(image.width)
            let height = CGFloat(image.height)
            let scale = Self.side * displayScale / max(min(width, height), 1)
            thumbnail = await UIImage(data: image.jpeg)?
                .byPreparingThumbnail(ofSize: CGSize(width: width * scale, height: height * scale))
        }
    }
}
