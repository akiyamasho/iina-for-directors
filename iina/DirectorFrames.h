#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN
@interface DirectorFrames : NSObject
- (void)generateForPath:(NSString *)path times:(NSArray<NSNumber *> *)times completion:(void (^)(NSInteger, NSImage *))completion NS_SWIFT_NAME(generate(path:times:completion:));
- (void)cancel;
@end
NS_ASSUME_NONNULL_END
