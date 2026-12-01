import AppKit
import ImageIO
@preconcurrency import AVFoundation
import UtsushieCore

struct LoadedCapture: Sendable {
    let artifact: SharedArtifact
    let image: CGImage
}

enum RecentCaptureStore {
    static func files(in directory: URL) throws -> [RecentCaptureFile] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isHiddenKey, .contentModificationDateKey, .fileSizeKey]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        return RecentCaptures.all(files.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return RecentCaptureFile(url: url.standardizedFileURL, date: values.contentModificationDate ?? .distantPast,
                isRegularFile: values.isRegularFile == true, isHidden: values.isHidden == true, byteCount: values.fileSize ?? 0)
        })
    }
    /// 元画像を記憶する最新10件。列挙の後に消えたファイルで10位の画像を押し出さないよう、残っているものだけを数える。
    /// 消えたと確かめられない失敗や、1つも残っていないときは、フォルダを読めなくなったとみなしてnilを返す。記憶を絞らない合図にする。
    /// 件数に比例するので、メインスレッドの外で呼ぶ。
    static func newestExisting(_ files: [RecentCaptureFile]) -> [RecentCaptureFile]? {
        let sorted = RecentCaptures.all(files)
        var newest: [RecentCaptureFile] = [], missing: Set<URL> = []
        // lazyのfilterとprefixは同じ要素を何度も判定し、途中で消えると範囲が食い違うので、1件ずつ1回だけ確かめる。
        for file in sorted {
            // fileExistsは、消えたときも確かめられなかったときもfalseを返すので、エラーの種類で分ける。
            do { _ = try FileManager.default.attributesOfItem(atPath: file.url.path) }
            catch CocoaError.fileReadNoSuchFile { missing.insert(file.url.deletingLastPathComponent()); continue }
            catch { return nil }
            newest.append(file)
            if newest.count == RecentCaptures.limit { break }
        }
        // 親のフォルダが無いときも同じエラーになる。NASの切断などで保存フォルダごと見えなくなったら、ファイルが消えたとみなさない。
        guard missing.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        return newest.isEmpty && !sorted.isEmpty ? nil : newest
    }
    /// 一覧は縮小した絵だけを読む。編集時に記憶が無い画像だけ全ピクセルをデコードする。
    static func load(_ file: RecentCaptureFile, maximumPixelSize: Int? = nil) async throws -> LoadedCapture {
        guard let kind = file.kind else { throw CaptureError.unavailable("この形式は開けません") }
        let bytes = try FileManager.default.attributesOfItem(atPath: file.url.path)[.size] as? NSNumber
        if kind == .webP {
            return try await Task.detached(priority: .userInitiated) {
                guard let source = CGImageSourceCreateWithURL(file.url as CFURL, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int else {
                    throw CaptureError.unavailable("保存したWebPを読めませんでした")
                }
                let image: CGImage?
                if let maximumPixelSize {
                    image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
                        kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                } else { image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }
                guard let image else { throw CaptureError.unavailable("保存したWebPを読めませんでした") }
                return LoadedCapture(artifact: SharedArtifact(url: file.url, kind: .webP, width: width, height: height,
                    byteCount: bytes?.intValue ?? 0), image: image)
            }.value
        }
        let asset = AVURLAsset(url: file.url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.unavailable("保存したMP4を読めませんでした")
        }
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw CaptureError.unavailable("動画の長さを読めませんでした") }
        let generator = AVAssetImageGenerator(asset: asset); generator.appliesPreferredTrackTransform = true
        if let maximumPixelSize { generator.maximumSize = CGSize(width: maximumPixelSize, height: maximumPixelSize) }
        let image = try await generator.image(at: .zero).image
        return LoadedCapture(artifact: SharedArtifact(url: file.url, kind: .mp4, width: Int(size.width), height: Int(size.height),
            byteCount: bytes?.intValue ?? 0, duration: duration), image: image)
    }
}

@MainActor
final class ImageEditState {
    let original: CGImage
    var history: AnnotationHistory
    init(original: CGImage, history: AnnotationHistory) {
        self.original = original; self.history = history
    }
    /// 倍率が分からない画像は1xとして注釈を描く。
    convenience init(original: CGImage, scale: Double?) {
        self.init(original: original, history: AnnotationHistory(AnnotationDocument(scale: scale ?? 1)))
    }
}

/// 覚えるのは列挙を待たずに行い、最新10件から外れた分は後から届く列挙の結果で外す。
/// 列挙はメインスレッドの外で行うので、結果が届く前に別の画像を覚えることがある。
@MainActor
final class RecentImageMemory {
    private var states: [URL: (state: ImageEditState, stamp: Int)] = [:]
    private var clock = 0
    var count: Int { states.count }
    /// 列挙を始める直前に取る。これより後に覚えた画像は、その列挙の結果に無くても外さない。
    var mark: Int { clock }
    func state(for url: URL) -> ImageEditState? { states[url.standardizedFileURL]?.state }
    func remove(_ urls: Set<URL>) {
        for url in urls { states.removeValue(forKey: url.standardizedFileURL) }
    }
    func remember(_ state: ImageEditState, at url: URL) {
        clock += 1
        states[url.standardizedFileURL] = (state, clock)
    }
    /// `mark`を渡さなければ、最新10件に無い画像をすべて外す。
    func retain(_ files: [RecentCaptureFile], since mark: Int? = nil) {
        let urls = Set(RecentCaptures.newest(files).map { $0.url.standardizedFileURL })
        states = states.filter { url, entry in
            if urls.contains(url) { return true }
            guard let mark else { return false }
            return entry.stamp > mark
        }
    }
    func limitToLastRemembered() {
        let kept = Set(states.sorted { $0.value.stamp > $1.value.stamp }.prefix(RecentCaptures.limit).map(\.key))
        states = states.filter { kept.contains($0.key) }
    }
}
