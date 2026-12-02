#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 映像のAVAssetWriterInputを作る。出力設定をエンコーダーが拒めばnilを返す。
/// AVAssetWriterInputは拒んだ設定をNSExceptionで知らせ、Swiftからは受けられずにプロセスごと落ちるため、ここで受ける。
/// 例: ハードウェアのエンコーダーが埋まると、画質一定の指定を持たないソフトウェアのエンコーダーで確かめられる。
AVAssetWriterInput *_Nullable UTSMakeVideoWriterInput(NSDictionary<NSString *, id> *outputSettings);

NS_ASSUME_NONNULL_END
