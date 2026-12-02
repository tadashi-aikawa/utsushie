#import "UtsushieObjC.h"

#if !__has_feature(objc_arc)
#error "ARCで組む"
#endif

AVAssetWriterInput *_Nullable UTSMakeVideoWriterInput(NSDictionary<NSString *, id> *outputSettings) {
    // Swiftのフレームを例外で巻き戻さないよう、作成から受けるまでをこの関数の中で閉じる。
    @try {
        return [[AVAssetWriterInput alloc] initWithMediaType:AVMediaTypeVideo outputSettings:outputSettings];
    } @catch (NSException *exception) {
        if (![exception.name isEqualToString:NSInvalidArgumentException]) @throw;
        return nil;
    }
}
