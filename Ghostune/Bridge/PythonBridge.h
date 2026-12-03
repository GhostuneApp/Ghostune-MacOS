#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Thin wrapper around the embedded CPython interpreter.
/// All calls must be made from the same serial queue.
@interface PythonBridge : NSObject
/// Starts Python. `extraPath` (optional) is put first on sys.path, used for an updated yt-dlp zip.
+ (nullable NSString *)startWithExtraPath:(nullable NSString *)extraPath;
/// Calls `bridge.<function>(json)` and returns its JSON string result.
+ (NSString *)call:(NSString *)function json:(NSString *)json;
@end

NS_ASSUME_NONNULL_END
