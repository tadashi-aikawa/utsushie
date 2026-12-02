@preconcurrency import AVFoundation
import OSLog
import VideoToolbox
import UtsushieCore
import UtsushieObjC

enum VideoEncoding {
    /// 小の画質。画面録画の実測で、大に比べて0.65は約1/5、0.75は約1/3の容量だった。
    static let compactQuality = 0.7
    /// 小のキーフレーム間隔(秒)。長いほど小さいが、編集画面のコマ取得とシークが遅くなる。
    static let compactKeyFrameSeconds = 10
    private static let log = Logger(subsystem: "com.tadashi-aikawa.utsushie", category: "Recording")

    /// 映像の入力を作る。小の設定をその時点のエンコーダーが受け付けなければ、大の設定で作る。
    /// ハードウェアのエンコーダーは同時に使えるセッションに全プロセスで上限があり、M4 Pro・macOS 26.7.3の実測では32だった。
    /// 埋まると画質一定の指定を持たないソフトウェアのエンコーダーで確かめられ、小のままでは例外で落ちる。
    /// 埋まるのは主に並列で走るテストで、全件の実測では最大28セッションほどを同時に使った。
    /// 実際の利用では録画・書き出しごとに1セッションなので、ほぼ起きない。テストで落ちないためのフォールバックで、利用者向けの仕様にはしない。
    /// 作った後に埋まっても書き出しは続くので、確かめるのは作る時だけでよい。
    /// - Parameter make: 小の入力の作成。拒まれたらnil。試験でcanApplyの後に埋まった場合を再現するために差し替える。
    static func videoInput(for writer: AVAssetWriter, width: Int, height: Int, fps: Int, compression: VideoCompression,
                           make: ([String: Any]) -> AVAssetWriterInput? = UTSMakeVideoWriterInput) -> AVAssetWriterInput {
        if compression == .compact {
            let compact = settings(width: width, height: height, fps: fps, compression: .compact)
            // canApplyで確かめてから作るまでの間に埋まることもあるため、作成の例外も受ける。
            if writer.canApply(outputSettings: compact, forMediaType: .video), let input = make(compact) { return input }
            log.notice("エンコーダーが画質一定の指定を受け付けないため、容量の大の設定で書きます")
        }
        return AVAssetWriterInput(mediaType: .video, outputSettings: settings(width: width, height: height, fps: fps, compression: .standard))
    }

    /// 出力設定そのもの。エンコーダーが受け付けるかは確かめないので、入力はvideoInputで作る。
    static func settings(width: Int, height: Int, fps: Int, compression: VideoCompression) -> [String: Any] {
        var properties: [String: Any] = [AVVideoExpectedSourceFrameRateKey: fps, AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel]
        switch compression {
        case .compact:
            // 画面録画の実測では、平均ビットレートの指定より画質一定のほうが静止した画面を小さく書けた。
            // AVVideoQualityKeyのH.264での扱いは公開仕様にないため、VideoToolboxのキーを渡す。AVVideoQualityKeyも同じ文字列。
            properties[kVTCompressionPropertyKey_Quality as String] = compactQuality
            properties[AVVideoMaxKeyFrameIntervalKey] = fps * compactKeyFrameSeconds
            // VFRでは静止中のコマが少ないため、コマ数だけでなく秒でも間隔を区切る。
            properties[AVVideoMaxKeyFrameIntervalDurationKey] = compactKeyFrameSeconds
        case .standard:
            properties[AVVideoAverageBitRateKey] = min(40_000_000, max(500_000, Int(Double(width * height * fps) * 0.12)))
            properties[AVVideoMaxKeyFrameIntervalKey] = fps * 2
        }
        return [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: properties]
    }
    /// 録画と編集の音。入力の標本化周波数とチャンネル数はwriterが変換する。
    static var audioSettings: [String: Any] { [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                                               AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000] }
    /// 読み取りと混ぜ合わせに使う中間の形式。
    static var pcmSettings: [String: Any] { [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000,
                                             AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                                             AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false] }
}
