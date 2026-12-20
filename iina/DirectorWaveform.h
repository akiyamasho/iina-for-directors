#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface DirectorWaveform : NSObject
- (void)generateForPath:(NSString *)path duration:(double)duration frameTimes:(void (^)(NSData *))frameTimes completion:(void (^)(NSData *))completion NS_SWIFT_NAME(generate(path:duration:frameTimes:completion:));
- (void)cancel;
@end
NS_ASSUME_NONNULL_END
