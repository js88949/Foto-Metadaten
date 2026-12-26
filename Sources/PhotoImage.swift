import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

/// Round to a few reusable sizes so moving a slider or resizing a window does
/// not generate a different cached image for every single pixel.
struct PhotoImageRequest: Hashable, Sendable {
    static let sizes = [128, 256, 384, 512, 768, 1024, 1536, 2048, 3072, 4096, 5120, 6144, 8192]
    let url: URL
    let pixelSize: Int
    let revision: Int
    let decodeRaw: Bool

    init(url: URL, points: CGFloat, scale: CGFloat, revision: Int = 0, decodeRaw: Bool = false) {
        let scaled = points * scale
        let requested = scaled.isFinite ? max(1, Int(min(8192, ceil(scaled)))) : 512
        self.init(url: url, pixelSize: Self.sizes.first(where: { $0 >= requested }) ?? 8192, revision: revision, decodeRaw: decodeRaw)
    }

    private init(url: URL, pixelSize: Int, revision: Int, decodeRaw: Bool) {
        self.url = url
        self.pixelSize = pixelSize
        self.revision = revision
        self.decodeRaw = decodeRaw
    }

    func resizing(to size: Int) -> PhotoImageRequest {
        PhotoImageRequest(url: url, pixelSize: size, revision: revision, decodeRaw: decodeRaw)
    }

    var cacheKey: NSString { "\(revision)|\(decodeRaw)|\(pixelSize)|\(url.path)" as NSString }
    var isThumbnail: Bool { pixelSize <= 768 }
}

/// The immutable CGImage can safely be decoded on a worker and drawn by SwiftUI.
final class LoadedPhotoImage: @unchecked Sendable {
    let image: CGImage
    let originalLongestSide: Int
    var longestSide: Int { max(image.width, image.height) }
    var memoryCost: Int { image.bytesPerRow * image.height }

    init(image: CGImage, originalLongestSide: Int) {
        self.image = image
        self.originalLongestSide = originalLongestSide
    }

    func satisfies(_ request: PhotoImageRequest) -> Bool {
        longestSide >= max(1, min(originalLongestSide, request.pixelSize) - 1)
    }
}

/// A bounded worker queue keeps scrolling responsive. Multiple views requesting
/// the same image share a single decode, and off-screen requests are cancelled
/// before they reach the decoder whenever possible.
actor PhotoImageLoader {
    static let shared = PhotoImageLoader()

    private struct Pending {
        let token: UUID
        let operation: BlockOperation
        var waiters: [UUID: CheckedContinuation<LoadedPhotoImage?, Never>]
    }

    private let thumbnails = NSCache<NSString, LoadedPhotoImage>()
    private let previews = NSCache<NSString, LoadedPhotoImage>()
    private let workers = OperationQueue()
    private var pending: [PhotoImageRequest: Pending] = [:]

    init() {
        thumbnails.totalCostLimit = 128 * 1024 * 1024
        previews.totalCostLimit = 192 * 1024 * 1024
        workers.name = "Foto-Metadaten Bilddekodierung"
        workers.qualityOfService = .userInitiated
        workers.maxConcurrentOperationCount = min(3, max(2, ProcessInfo.processInfo.activeProcessorCount / 3))
    }

    private func cache(for request: PhotoImageRequest) -> NSCache<NSString, LoadedPhotoImage> {
        request.isThumbnail ? thumbnails : previews
    }

    /// In the detail views, immediately reuse a cached smaller preview whilst
    /// the appropriate higher resolution loads in the background.
    func cachedPreview(for request: PhotoImageRequest) -> LoadedPhotoImage? {
        if let match = cache(for: request).object(forKey: request.cacheKey) { return match }
        for size in PhotoImageRequest.sizes where size > request.pixelSize && size <= request.pixelSize * 2 {
            let larger = request.resizing(to: size)
            if larger.isThumbnail == request.isThumbnail,
               let match = cache(for: larger).object(forKey: larger.cacheKey) { return match }
        }
        for size in PhotoImageRequest.sizes.reversed() where size < request.pixelSize {
            let smaller = request.resizing(to: size)
            if let match = cache(for: smaller).object(forKey: smaller.cacheKey) { return match }
        }
        return nil
    }

    func load(_ request: PhotoImageRequest) async -> LoadedPhotoImage? {
        guard !Task.isCancelled else { return nil }
        if let cached = cachedPreview(for: request), cached.satisfies(request) { return cached }
        let waiter = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                if pending[request] != nil {
                    pending[request]?.waiters[waiter] = continuation
                    return
                }
                let token = UUID()
                let operation = BlockOperation()
                operation.queuePriority = request.isThumbnail ? .normal : .high
                operation.addExecutionBlock { [weak operation] in
                    guard operation?.isCancelled == false else { return }
                    let decoded = autoreleasepool { Self.decode(request) }
                    Task { await self.complete(request, token: token, result: decoded) }
                }
                pending[request] = Pending(token: token, operation: operation, waiters: [waiter: continuation])
                workers.addOperation(operation)
            }
        } onCancel: {
            Task { await self.cancel(request, waiter: waiter) }
        }
    }

    private func cancel(_ request: PhotoImageRequest, waiter: UUID) {
        guard var job = pending[request], let continuation = job.waiters.removeValue(forKey: waiter) else { return }
        continuation.resume(returning: nil)
        if job.waiters.isEmpty && !job.operation.isExecuting {
            job.operation.cancel()
            pending.removeValue(forKey: request)
        } else {
            pending[request] = job
        }
    }

    private func complete(_ request: PhotoImageRequest, token: UUID, result: LoadedPhotoImage?) {
        guard let job = pending[request], job.token == token else { return }
        pending.removeValue(forKey: request)
        if let result { cache(for: request).setObject(result, forKey: request.cacheKey, cost: result.memoryCost) }
        for continuation in job.waiters.values { continuation.resume(returning: result) }
    }

    private nonisolated static func decode(_ request: PhotoImageRequest) -> LoadedPhotoImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(request.url as CFURL, sourceOptions) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? request.pixelSize
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? request.pixelSize
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: request.decodeRaw || !PhotoFiles.isRaw(request.url) || request.pixelSize > 2048,
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: request.pixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { return nil }
        return LoadedPhotoImage(image: image, originalLongestSide: max(width, height))
    }
}

private struct PhotoImageRevisionKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var photoImageRevision: Int {
        get { self[PhotoImageRevisionKey.self] }
        set { self[PhotoImageRevisionKey.self] = newValue }
    }
}

struct PhotoThumbnail: View {
    let url: URL
    let size: CGFloat
    var decodeRaw = false
    var crossfade = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.photoImageRevision) private var revision
    @UIState private var displayed: LoadedPhotoImage?
    @UIState private var displayedRequest: PhotoImageRequest?

    private var request: PhotoImageRequest {
        PhotoImageRequest(url: url, points: size, scale: displayScale, revision: revision, decodeRaw: decodeRaw)
    }

    private var currentImage: LoadedPhotoImage? {
        guard displayedRequest?.url == url, displayedRequest?.revision == revision, displayedRequest?.decodeRaw == decodeRaw else { return nil }
        return displayed
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7).fill(.quaternary)
            // Hold the previous frame until the replacement has been decoded.
            if let image = crossfade ? displayed : currentImage {
                Image(decorative: image.image, scale: 1)
                    .resizable().aspectRatio(contentMode: .fit)
                    .id(crossfade ? displayedRequest?.url : nil)
                    .transition(.opacity)
            } else {
                Image(systemName: "photo").font(.title2).foregroundStyle(.secondary)
            }
        }
        .animation(crossfade && !reduceMotion ? .easeInOut(duration: 0.15) : nil, value: displayedRequest?.url)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .task(id: request) {
            let target = request
            if let currentImage, currentImage.satisfies(target) { return }
            let loader = PhotoImageLoader.shared
            if currentImage == nil {
                let preview = await loader.cachedPreview(for: target)
                guard !Task.isCancelled else { return }
                if let preview { displayed = preview; displayedRequest = target }
                if preview?.satisfies(target) == true { return }
            } else {
                // Only request more pixels once zooming/resizing has settled.
                do { try await Task.sleep(nanoseconds: 120_000_000) } catch { return }
            }
            let result = await loader.load(target)
            guard !Task.isCancelled else { return }
            if let result {
                displayed = result
                displayedRequest = target
            } else if currentImage == nil {
                // A failed decode must never leave another photo under this filename.
                displayed = nil
                displayedRequest = nil
            }
        }
    }
}
