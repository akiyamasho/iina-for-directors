#import "DirectorWaveform.h"
#import <libavformat/avformat.h>
#import <libavcodec/avcodec.h>
#import <libavutil/samplefmt.h>
#import <stdatomic.h>
#import <math.h>

@interface DirectorWaveform () {
@public
  atomic_uint _generation;
  dispatch_queue_t _queue;
}
@end

typedef struct { __unsafe_unretained DirectorWaveform *owner; unsigned generation; } WaveInterrupt;

@implementation DirectorWaveform
- (instancetype)init {
  if ((self = [super init])) {
    atomic_init(&_generation, 0);
    _queue = dispatch_queue_create("com.iina.director.waveform", DISPATCH_QUEUE_SERIAL);
    dispatch_set_target_queue(_queue, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
  }
  return self;
}
- (void)cancel { atomic_fetch_add(&_generation, 1); }
static int interrupted(void *opaque) {
  WaveInterrupt *ctx = opaque;
  return atomic_load(&ctx->owner->_generation) != ctx->generation;
}
static double sampleValue(const uint8_t *p, enum AVSampleFormat fmt) {
  switch (av_get_packed_sample_fmt(fmt)) {
    case AV_SAMPLE_FMT_U8: return fabs(((double)*p - 128.0) / 128.0);
    case AV_SAMPLE_FMT_S16: { int16_t x; memcpy(&x,p,sizeof x); return fabs((double)x / 32768.0); }
    case AV_SAMPLE_FMT_S32: { int32_t x; memcpy(&x,p,sizeof x); return fabs((double)x / 2147483648.0); }
    case AV_SAMPLE_FMT_FLT: { float x; memcpy(&x,p,sizeof x); return isfinite(x) ? fabs(x) : 0; }
    case AV_SAMPLE_FMT_DBL: { double x; memcpy(&x,p,sizeof x); return isfinite(x) ? fabs(x) : 0; }
    case AV_SAMPLE_FMT_S64: { int64_t x; memcpy(&x,p,sizeof x); return fabs((double)x / 9223372036854775808.0); }
    default: return 0;
  }
}
- (void)generateForPath:(NSString *)path duration:(double)duration completion:(void (^)(NSData *))completion {
  unsigned generation = atomic_fetch_add(&_generation, 1) + 1;
  NSString *localPath = [path copy];
  dispatch_async(_queue, ^{
    WaveInterrupt interrupt = { self, generation };
    AVFormatContext *format = NULL;
    AVCodecContext *codec = NULL;
    AVPacket *packet = NULL;
    AVFrame *frame = NULL;
    NSMutableData *peaks = nil;
    BOOL decoded = NO;
    if (!isfinite(duration) || duration <= 0 || localPath.length == 0 || interrupted(&interrupt)) goto done;
    // A fixed upper bound keeps even very long media allocations modest.
    NSUInteger count = (NSUInteger)fmin(600000.0, fmax(1.0, ceil(duration * 100.0)));
    peaks = [NSMutableData dataWithLength:count];
    if (!peaks) goto done;
    format = avformat_alloc_context();
    if (!format) goto done;
    format->interrupt_callback = (AVIOInterruptCB){ interrupted, &interrupt };
    if (avformat_open_input(&format, localPath.fileSystemRepresentation, NULL, NULL) < 0 ||
        avformat_find_stream_info(format, NULL) < 0) goto done;
    int streamIndex = av_find_best_stream(format, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
    if (streamIndex < 0) goto done;
    AVStream *stream = format->streams[streamIndex];
    const AVCodec *decoder = avcodec_find_decoder(stream->codecpar->codec_id);
    if (!decoder || !(codec = avcodec_alloc_context3(decoder)) ||
        avcodec_parameters_to_context(codec, stream->codecpar) < 0 || avcodec_open2(codec, decoder, NULL) < 0) goto done;
    packet = av_packet_alloc(); frame = av_frame_alloc();
    if (!packet || !frame) goto done;
    double fallbackTime = 0;
    CFAbsoluteTime nextUpdate = CFAbsoluteTimeGetCurrent() + 0.35;
    for (unsigned i = 0; i < format->nb_streams; i++) {
      if (i != streamIndex) format->streams[i]->discard = AVDISCARD_ALL;
    }
    while (!interrupted(&interrupt)) {
      int readResult = av_read_frame(format, packet);
      if (readResult < 0) avcodec_send_packet(codec, NULL);
      else if (packet->stream_index == streamIndex) avcodec_send_packet(codec, packet);
      av_packet_unref(packet);
      while (!interrupted(&interrupt) && avcodec_receive_frame(codec, frame) == 0) {
        int channels = frame->ch_layout.nb_channels;
        int rate = frame->sample_rate;
        enum AVSampleFormat fmt = (enum AVSampleFormat)frame->format;
        int bytes = av_get_bytes_per_sample(fmt);
        if (channels <= 0 || channels > 64 || rate <= 0 || bytes <= 0 || !frame->extended_data) { av_frame_unref(frame); continue; }
        double start = frame->best_effort_timestamp == AV_NOPTS_VALUE ? fallbackTime : frame->best_effort_timestamp * av_q2d(stream->time_base);
        if (frame->best_effort_timestamp != AV_NOPTS_VALUE && format->start_time != AV_NOPTS_VALUE)
          start -= (double)format->start_time / AV_TIME_BASE;
        if (!isfinite(start)) start = fallbackTime;
        BOOL planar = av_sample_fmt_is_planar(fmt);
        int step = MAX(1, rate / 4000);
        uint8_t *out = peaks.mutableBytes;
        for (int i = 0; i < frame->nb_samples; i += step) {
          double t = start + (double)i / rate;
          if (t < 0 || t >= duration) continue;
          double peak = 0;
          for (int c = 0; c < channels; c++) {
            const uint8_t *base = frame->extended_data[planar ? c : 0];
            if (base) peak = fmax(peak, sampleValue(base + (planar ? i : (size_t)i * channels + c) * bytes, fmt));
          }
          NSUInteger bin = MIN(count - 1, (NSUInteger)(t / duration * count));
          out[bin] = MAX(out[bin], (uint8_t)(fmin(1.0, peak) * 255.0));
        }
        fallbackTime = start + (double)frame->nb_samples / rate;
        decoded = YES;
        if (CFAbsoluteTimeGetCurrent() >= nextUpdate) {
          nextUpdate = CFAbsoluteTimeGetCurrent() + 1;
          NSData *partial = [peaks copy];
          dispatch_async(dispatch_get_main_queue(), ^{
            if (atomic_load(&self->_generation) == generation) completion(partial);
          });
        }
        av_frame_unref(frame);
      }
      if (readResult < 0) break;
    }
  done:
    if (!decoded) peaks = nil;
    av_frame_free(&frame); av_packet_free(&packet); avcodec_free_context(&codec); avformat_close_input(&format);
    NSData *result = [peaks copy] ?: [NSData data];
    dispatch_async(dispatch_get_main_queue(), ^{ if (atomic_load(&self->_generation) == generation) completion(result); });
  });
}
@end
