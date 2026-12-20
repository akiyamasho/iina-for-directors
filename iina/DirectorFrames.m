#import "DirectorFrames.h"
#import <math.h>
#import <libavformat/avformat.h>
#import <libavcodec/avcodec.h>
#import <libswscale/swscale.h>

/// One decoder per strip or drag session, confined to the owning serial queue.
/// Cache only small rendered frames. Never pin a GOP of full-resolution surfaces.
@interface DirectorDecoder : NSObject {
  AVFormatContext *_format;
  AVCodecContext *_codec;
  AVPacket *_packet;
  AVFrame *_frame;
  struct SwsContext *_scale;
  int _video;
  int64_t _origin;
  double _tick;
  double _last;
  NSMutableDictionary<NSNumber *, NSImage *> *_cache;
  NSMutableArray<NSNumber *> *_order;
}
@property(nonatomic, readonly) NSString *path;
@end

@implementation DirectorDecoder
- (void)dealloc {
  sws_freeContext(_scale);
  av_packet_free(&_packet);
  av_frame_free(&_frame);
  avcodec_free_context(&_codec);
  avformat_close_input(&_format);
}

- (instancetype)initWithPath:(NSString *)path {
  if (!(self = [super init])) return nil;
  _path = [path copy];
  _last = -INFINITY;
  _cache = [NSMutableDictionary dictionary];
  _order = [NSMutableArray array];
  if (!path.isAbsolutePath || avformat_open_input(&_format, path.fileSystemRepresentation, NULL, NULL) < 0 ||
      avformat_find_stream_info(_format, NULL) < 0) return nil;
  _video = av_find_best_stream(_format, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
  if (_video < 0) return nil;
  AVStream *stream = _format->streams[_video];
  if (stream->time_base.num <= 0 || stream->time_base.den <= 0) return nil;
  _tick = av_q2d(stream->time_base);
  _origin = _format->start_time != AV_NOPTS_VALUE
    ? av_rescale_q(_format->start_time, AV_TIME_BASE_Q, stream->time_base)
    : (stream->start_time != AV_NOPTS_VALUE ? stream->start_time : 0);
  const AVCodec *decoder = avcodec_find_decoder(stream->codecpar->codec_id);
  if (!decoder || !(_codec = avcodec_alloc_context3(decoder)) ||
      avcodec_parameters_to_context(_codec, stream->codecpar) < 0) return nil;
  _codec->thread_count = 2;
  if (avcodec_open2(_codec, decoder, NULL) < 0) return nil;
  _packet = av_packet_alloc();
  _frame = av_frame_alloc();
  if (!_packet || !_frame) return nil;
  for (unsigned i = 0; i < _format->nb_streams; i++) {
    if (i != _video) _format->streams[i]->discard = AVDISCARD_ALL;
  }
  return self;
}

- (NSImage *)thumbnail {
  if (_frame->width <= 0 || _frame->height <= 0) return nil;
  double factor = fmin(320.0 / _frame->width, 180.0 / _frame->height);
  int width = MAX(1, (int)lrint(_frame->width * factor));
  int height = MAX(1, (int)lrint(_frame->height * factor));
  NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
    pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
    isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:((width * 4 + 63) & ~63) bitsPerPixel:32];
  if (!bitmap.bitmapData) return nil;
  _scale = sws_getCachedContext(_scale, _frame->width, _frame->height, _frame->format,
                                width, height, AV_PIX_FMT_RGBA, SWS_FAST_BILINEAR, NULL, NULL, NULL);
  if (!_scale) return nil;
  uint8_t *planes[4] = { bitmap.bitmapData };
  int strides[4] = { (int)bitmap.bytesPerRow };
  if (sws_scale(_scale, (const uint8_t * const *)_frame->data, _frame->linesize, 0,
                _frame->height, planes, strides) != height) return nil;
  NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(width, height)];
  [image addRepresentation:bitmap];
  return image;
}

- (BOOL)readFrameWhile:(BOOL (^)(void))current {
  for (;;) {
    int result = avcodec_receive_frame(_codec, _frame);
    if (result == 0) return YES;
    if (result != AVERROR(EAGAIN)) return NO;
    int read;
    do {
      if (!current()) return NO;
      read = av_read_frame(_format, _packet);
      if (read < 0 || _packet->stream_index == _video) break;
      av_packet_unref(_packet);
    } while (YES);
    int sent = avcodec_send_packet(_codec, read < 0 ? NULL : _packet);
    av_packet_unref(_packet);
    if (sent < 0) return NO;
  }
}

- (NSImage *)imageAt:(double)seconds current:(BOOL (^)(void))current {
  double ticks = seconds / _tick;
  if (!isfinite(ticks) || ticks < 0 || ticks >= INT64_MAX / 2 || _origin > INT64_MAX / 2) return nil;
  int64_t target = _origin + llround(ticks);
  NSImage *hit = _cache[@(target)];
  if (hit) return hit;
  if (seconds <= _last || seconds - _last > 1.0) {
    if (av_seek_frame(_format, _video, target, AVSEEK_FLAG_BACKWARD) < 0) return nil;
    avcodec_flush_buffers(_codec);
    _last = -INFINITY;
  }
  while (current()) {
    if (![self readFrameWhile:current]) { _last = -INFINITY; return nil; }
    int64_t pts = _frame->best_effort_timestamp;
    if (pts == AV_NOPTS_VALUE) { av_frame_unref(_frame); continue; }
    _last = ((double)pts - _origin) * _tick;
    // On backward misses, retain a short runway of preceding frames so the
    // next reverse steps don't seek back to the same keyframe over and over.
    BOOL reached = pts >= target;
    NSImage *image = nil;
    if (reached || seconds - _last <= 0.4) {
      image = _cache[@(pts)];
      if (!image && (image = [self thumbnail])) {
        if (_order.count >= 48) {
          [_cache removeObjectForKey:_order.firstObject];
          [_order removeObjectAtIndex:0];
        }
        _cache[@(pts)] = image;
        [_order addObject:@(pts)];
      }
    }
    av_frame_unref(_frame);
    if (reached) return image;
  }
  return nil;
}
@end

@interface DirectorFrames ()
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic) NSUInteger generation;
@property(nonatomic, strong) DirectorDecoder *decoder;
@end

@implementation DirectorFrames
- (instancetype)init {
  if ((self = [super init])) _queue = dispatch_queue_create("com.iina.director.frames", DISPATCH_QUEUE_SERIAL);
  return self;
}
- (void)cancel {
  @synchronized (self) { self.generation++; }
  dispatch_async(self.queue, ^{ self.decoder = nil; });
}

- (void)generateForPath:(NSString *)path times:(NSArray<NSNumber *> *)times completion:(void (^)(NSInteger, NSImage *))completion {
  NSUInteger token;
  @synchronized (self) { token = ++self.generation; }
  BOOL (^current)(void) = ^BOOL{ @synchronized (self) { return self.generation == token; } };
  NSArray<NSNumber *> *targets = [times copy];
  dispatch_async(self.queue, ^{
    if (!current()) return;
    if (![self.decoder.path isEqualToString:path]) self.decoder = [[DirectorDecoder alloc] initWithPath:path];
    if (!self.decoder) return;
    for (NSUInteger i = 0; i < targets.count && current(); i++) {
      @autoreleasepool {
        NSImage *image = [self.decoder imageAt:targets[i].doubleValue current:current];
        if (image && current()) dispatch_async(dispatch_get_main_queue(), ^{
          if (current()) completion((NSInteger)i, image);
        });
      }
    }
    // A page already owns its thumbnail images. Release full-size decoder
    // buffers when done. Single-target requests reuse them until mouse up.
    if (targets.count > 1 && current()) self.decoder = nil;
  });
}
@end
