#import "DirectorFrames.h"
#import <math.h>
#import <stdint.h>
#import <libavformat/avformat.h>
#import <libavcodec/avcodec.h>
#import <libavutil/imgutils.h>
#import <libswscale/swscale.h>

@interface DirectorFrames ()
@property (nonatomic) dispatch_queue_t queue;
@property (nonatomic) NSUInteger generation;
@end

@implementation DirectorFrames
- (instancetype)init {
    if ((self = [super init])) _queue = dispatch_queue_create("com.iina.director.frames", DISPATCH_QUEUE_SERIAL);
    return self;
}
- (void)cancel { @synchronized (self) { self.generation++; } }
- (BOOL)isCurrent:(NSUInteger)token { @synchronized (self) { return self.generation == token; } }
- (void)generateForPath:(NSString *)path times:(NSArray<NSNumber *> *)times completion:(void (^)(NSInteger, NSImage *))completion {
    NSUInteger token;
    @synchronized (self) { token = ++self.generation; }
    NSString *file = [path copy]; NSArray<NSNumber *> *targets = [times copy];
    dispatch_async(self.queue, ^{
        AVFormatContext *format = NULL; AVCodecContext *codec = NULL;
        AVFrame *frame = NULL; AVPacket *packet = NULL; struct SwsContext *scale = NULL;
        if (![self isCurrent:token] || avformat_open_input(&format, file.fileSystemRepresentation, NULL, NULL) < 0) goto done;
        if (avformat_find_stream_info(format, NULL) < 0) goto done;
        int streamIndex = av_find_best_stream(format, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
        if (streamIndex < 0) goto done;
        AVStream *stream = format->streams[streamIndex];
        const AVCodec *decoder = avcodec_find_decoder(stream->codecpar->codec_id);
        if (!decoder || !(codec = avcodec_alloc_context3(decoder))) goto done;
        codec->thread_count = 2;
        if (avcodec_parameters_to_context(codec, stream->codecpar) < 0 || avcodec_open2(codec, decoder, NULL) < 0) goto done;
        frame = av_frame_alloc(); packet = av_packet_alloc();
        if (!frame || !packet) goto done;
        if (stream->time_base.num <= 0 || stream->time_base.den <= 0) goto done;
        int64_t origin = format->start_time != AV_NOPTS_VALUE ? av_rescale_q(format->start_time, AV_TIME_BASE_Q, stream->time_base) : (stream->start_time != AV_NOPTS_VALUE ? stream->start_time : 0);
        double lastTarget = -1000; int64_t decoded = INT64_MIN; BOOL eof = NO;
        for (NSUInteger i = 0; i < targets.count && [self isCurrent:token]; i++) {
            double seconds = targets[i].doubleValue;
            if (!isfinite(seconds) || seconds < 0) continue;
            double ticks = seconds / av_q2d(stream->time_base);
            if (!isfinite(ticks) || ticks >= INT64_MAX / 2 || origin > INT64_MAX / 2) continue;
            int64_t target = origin + llround(ticks);
            BOOL sparse = (i > 0 && seconds - lastTarget > 3.0);
            if (i == 0 || sparse || seconds < lastTarget || eof) {
                if (av_seek_frame(format, streamIndex, target, AVSEEK_FLAG_BACKWARD) < 0) continue;
                avcodec_flush_buffers(codec); decoded = INT64_MIN; eof = NO;
            }
            lastTarget = seconds;
            BOOL found = NO;
            while ([self isCurrent:token]) {
                int result = avcodec_receive_frame(codec, frame);
                if (result == 0) {
                    decoded = frame->best_effort_timestamp;
                    if (decoded != AV_NOPTS_VALUE && (sparse || decoded >= target - (target > INT64_MIN ? 1 : 0))) { found = YES; break; }
                    av_frame_unref(frame); continue;
                }
                if (result == AVERROR_EOF) { eof = YES; break; }
                if (result != AVERROR(EAGAIN)) break;
                int read;
                do { read = av_read_frame(format, packet); if (read < 0 || packet->stream_index == streamIndex) break; av_packet_unref(packet); } while ([self isCurrent:token]);
                if (read < 0) { if (avcodec_send_packet(codec, NULL) < 0) break; continue; }
                avcodec_send_packet(codec, packet); av_packet_unref(packet);
            }
            if (!found || frame->width <= 0 || frame->height <= 0) continue;
            int width = 176, height = MAX(1, (int)lrint((double)frame->height * width / frame->width));
            if (height > 100) { height = 100; width = MAX(1, (int)lrint((double)frame->width * height / frame->height)); }
            NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:width * 4 bitsPerPixel:32];
            if (!bitmap) { av_frame_unref(frame); continue; }
            scale = sws_getCachedContext(scale, frame->width, frame->height, frame->format, width, height, AV_PIX_FMT_RGBA, SWS_BILINEAR, NULL, NULL, NULL);
            if (scale && bitmap.bitmapData) {
                uint8_t *planes[4] = { bitmap.bitmapData, NULL, NULL, NULL }; int strides[4] = { (int)bitmap.bytesPerRow, 0, 0, 0 };
                sws_scale(scale, (const uint8_t * const *)frame->data, frame->linesize, 0, frame->height, planes, strides);
                NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(width, height)]; [image addRepresentation:bitmap];
                dispatch_async(dispatch_get_main_queue(), ^{ if ([self isCurrent:token]) completion((NSInteger)i, image); });
            }
            av_frame_unref(frame);
        }
    done:
        sws_freeContext(scale); av_packet_free(&packet); av_frame_free(&frame); avcodec_free_context(&codec); avformat_close_input(&format);
    });
}
@end
