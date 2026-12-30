#include "MKVReader.h"
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libswscale/swscale.h>
#include <libswresample/swresample.h>
#include <stdlib.h>
#include <string.h>

struct MKVReader {
    AVFormatContext *file;
    AVCodecContext *codec;
    AVStream *stream;
    AVPacket *packet;
    AVFrame *frame, *next;
    struct SwsContext *scale;
    SwrContext *resample;
    int64_t origin, current, upcoming, cursor, audioStart;
    float *pcm;
    int capacity, count;
    int outputWidth;
    bool eof;
};

static const AVRational ms = {1, 1000};
static const AVRational samples = {1, 48000};

void mkvClose(MKVReader *r) {
    av_frame_free(&r->frame);
    av_frame_free(&r->next);
    av_packet_free(&r->packet);
    avcodec_free_context(&r->codec);
    avformat_close_input(&r->file);
    sws_freeContext(r->scale);
    swr_free(&r->resample);
    free(r->pcm);
    free(r);
}

static bool openMatroska(const char *path, AVFormatContext **file) {
    AVDictionary *opts = NULL;
    av_dict_set(&opts, "protocol_whitelist", "file", 0);
    const AVInputFormat *mkv = av_find_input_format("matroska");
    int result = mkv ? avformat_open_input(file, path, mkv, &opts) : -1;
    av_dict_free(&opts);
    return result >= 0 && avformat_find_stream_info(*file, NULL) >= 0;
}

MKVReader *mkvOpen(const char *path, bool audio) {
    MKVReader *r = calloc(1, sizeof(*r));
    if (!r) return NULL;
    r->current = r->upcoming = -1;
    if (!openMatroska(path, &r->file)) goto fail;
    const AVCodec *decoder = NULL;
    int index = av_find_best_stream(r->file, audio ? AVMEDIA_TYPE_AUDIO : AVMEDIA_TYPE_VIDEO,
                                    -1, -1, &decoder, 0);
    if (index < 0 || !decoder) goto fail;
    r->stream = r->file->streams[index];
    r->origin = r->file->start_time == AV_NOPTS_VALUE ? 0 : r->file->start_time / 1000;
    r->codec = avcodec_alloc_context3(decoder);
    r->packet = av_packet_alloc();
    r->frame = av_frame_alloc();
    r->next = av_frame_alloc();
    if (!r->codec || !r->packet || !r->frame || !r->next ||
        avcodec_parameters_to_context(r->codec, r->stream->codecpar) < 0) goto fail;
    r->codec->pkt_timebase = r->stream->time_base;
    r->codec->thread_count = audio ? 1 : 3;
    if (avcodec_open2(r->codec, decoder, NULL) < 0) goto fail;
    if (audio) {
        AVChannelLayout stereo = AV_CHANNEL_LAYOUT_STEREO;
        if (swr_alloc_set_opts2(&r->resample, &stereo, AV_SAMPLE_FMT_FLT, 48000,
                                &r->codec->ch_layout, r->codec->sample_fmt, r->codec->sample_rate,
                                0, NULL) < 0 || swr_init(r->resample) < 0) goto fail;
    }
    return r;
fail:
    mkvClose(r);
    return NULL;
}

int64_t mkvDuration(MKVReader *r) { return r->file->duration / 1000; }

double mkvAspect(MKVReader *r) {
    AVRational ratio = av_guess_sample_aspect_ratio(r->file, r->stream, NULL);
    double pixel = ratio.num && ratio.den ? av_q2d(ratio) : 1;
    return pixel * r->codec->width / r->codec->height;
}

static bool seekTo(MKVReader *r, int64_t time) {
    int64_t target = av_rescale_q(time + r->origin, ms, r->stream->time_base);
    if (av_seek_frame(r->file, r->stream->index, target, AVSEEK_FLAG_BACKWARD) < 0) return false;
    avcodec_flush_buffers(r->codec);
    av_frame_unref(r->frame);
    av_frame_unref(r->next);
    r->current = r->upcoming = -1;
    r->eof = false;
    return true;
}

static bool decode(MKVReader *r, AVFrame *frame) {
    while (true) {
        int result = avcodec_receive_frame(r->codec, frame);
        if (result == 0) return true;
        if (result != AVERROR(EAGAIN) || r->eof) return false;
        do {
            av_packet_unref(r->packet);
            if (av_read_frame(r->file, r->packet) < 0) {
                r->eof = true;
                avcodec_send_packet(r->codec, NULL);
                break;
            }
        } while (r->packet->stream_index != r->stream->index);
        if (!r->eof && avcodec_send_packet(r->codec, r->packet) < 0) return false;
    }
}

static int64_t timestamp(MKVReader *r, int64_t pts) {
    return av_rescale_q(pts, r->stream->time_base, ms) - r->origin;
}

static bool nextFrame(MKVReader *r) {
    if (r->upcoming >= 0) return true;
    while (decode(r, r->next)) {
        if (r->next->best_effort_timestamp == AV_NOPTS_VALUE) continue;
        int64_t t = timestamp(r, r->next->best_effort_timestamp);
        if (t > r->current) {
            r->upcoming = t;
            return true;
        }
    }
    return false;
}

int64_t mkvNextTime(MKVReader *r) {
    return r->upcoming >= 0 ? r->upcoming : INT64_MAX;
}

int64_t mkvFrame(MKVReader *r, int64_t time, int direction, int maxWidth, MKVImage output) {
    int64_t old = r->current;
    if (direction < 0) time = time > 0 ? time - 1 : 0;
    if (time < r->current || time > r->current + 1000 || direction < 0) {
        if (!seekTo(r, time)) return -1;
    }
    bool changed = false;
    while (nextFrame(r)) {
        if (r->current >= 0 && r->upcoming > time && direction <= 0) break;
        av_frame_unref(r->frame);
        av_frame_move_ref(r->frame, r->next);
        r->current = r->upcoming;
        r->upcoming = -1;
        changed = true;
        if (direction > 0 && r->current > time) break;
    }
    if (!changed && old < 0) return -1;
    AVFrame *f = r->frame;
    if (r->current < 0 || f->width <= 0 || f->height <= 0 || f->width > 8192 || f->height > 8192) return -1;
    int width = f->width, height = f->height;
    if (maxWidth <= 0 || maxWidth > 1920) maxWidth = 1920;
    if (width > maxWidth) {
        height = (height * maxWidth + width / 2) / width;
        width = maxWidth;
    }
    if (!changed && width == r->outputWidth) return old;
    r->scale = sws_getCachedContext(r->scale, f->width, f->height, f->format, width, height,
                                    AV_PIX_FMT_BGRA, SWS_BILINEAR, NULL, NULL, NULL);
    uint8_t *pixels = malloc((size_t)width * height * 4 + 64);
    if (!pixels || !r->scale) { free(pixels); return -1; }
    int stride[] = {width * 4, 0, 0, 0};
    uint8_t *planes[] = {pixels, NULL, NULL, NULL};
    int converted = sws_scale(r->scale, (const uint8_t * const *)f->data, f->linesize, 0, f->height, planes, stride);
    if (converted != height) { free(pixels); return -1; }
    r->outputWidth = width;
    output(pixels, width, height);
    return r->current;
}

bool mkvAudioSeek(MKVReader *r, int64_t time) {
    r->cursor = time * 48;
    r->count = 0;
    swr_close(r->resample);
    return swr_init(r->resample) >= 0 && seekTo(r, time);
}

int mkvAudio(MKVReader *r, float *stereo, int length) {
    int written = 0;
    while (written < length) {
        if (r->cursor >= r->audioStart + r->count || !r->count) {
            if (!decode(r, r->frame)) break;
            AVFrame *f = r->frame;
            int size = swr_get_out_samples(r->resample, f->nb_samples);
            if (size <= 0 || size > 480000) break;
            if (size > r->capacity) {
                float *newBuffer = realloc(r->pcm, size * 2 * sizeof(float));
                if (!newBuffer) break;
                r->pcm = newBuffer;
                r->capacity = size;
            }
            int64_t start = f->best_effort_timestamp == AV_NOPTS_VALUE ? r->cursor :
                av_rescale_q(f->best_effort_timestamp, r->stream->time_base, samples) - r->origin * 48;
            int64_t expected = r->audioStart + r->count;
            if (r->count && llabs(start - expected) <= 96) start = expected;
            r->audioStart = start;
            uint8_t *data = (uint8_t *)r->pcm;
            r->count = swr_convert(r->resample, &data, size, (const uint8_t **)f->extended_data, f->nb_samples);
            if (r->count < 0) break;
            continue;
        }
        int64_t offset = r->cursor - r->audioStart;
        int64_t available = offset < 0 ? -offset : r->count - offset;
        int n = available < length - written ? (int)available : length - written;
        if (offset < 0) memset(stereo + written * 2, 0, n * 2 * sizeof(float));
        else memcpy(stereo + written * 2, r->pcm + offset * 2, n * 2 * sizeof(float));
        written += n;
        r->cursor += n;
    }
    return written;
}

bool mkvPackets(MKVReader *r, MKVPacket output) {
    int status;
    while ((status = av_read_frame(r->file, r->packet)) >= 0) {
        bool ok = r->packet->stream_index != r->stream->index || r->packet->pts == AV_NOPTS_VALUE ||
            output(timestamp(r, r->packet->pts), (r->packet->flags & AV_PKT_FLAG_KEY) != 0);
        av_packet_unref(r->packet);
        if (!ok) return false;
    }
    return status == AVERROR_EOF;
}

bool mkvTracks(const char *path, MKVTrack output) {
    AVFormatContext *file = NULL;
    bool ok = openMatroska(path, &file);
    if (ok) {
        for (unsigned i = 0; i < file->nb_streams; i++) {
            AVStream *stream = file->streams[i];
            if (stream->codecpar->codec_type != AVMEDIA_TYPE_SUBTITLE) continue;
            const AVDictionaryEntry *language = av_dict_get(stream->metadata, "language", NULL, 0);
            const AVDictionaryEntry *title = av_dict_get(stream->metadata, "title", NULL, 0);
            output(i, avcodec_get_name(stream->codecpar->codec_id),
                   language ? language->value : "und", title ? title->value : "");
        }
    }
    avformat_close_input(&file);
    return ok;
}

bool mkvText(const char *path, int index, MKVText header, MKVText output) {
    AVFormatContext *file = NULL;
    AVPacket *packet = av_packet_alloc();
    bool ok = false;
    if (!packet || !openMatroska(path, &file) || index < 0 || (unsigned)index >= file->nb_streams)
        goto cleanup;
    AVStream *stream = file->streams[index];
    AVCodecParameters *params = stream->codecpar;
    if (params->codec_type != AVMEDIA_TYPE_SUBTITLE) goto cleanup;
    if (params->extradata_size > 0 && !header(0, 0, params->extradata, params->extradata_size)) goto cleanup;
    int64_t origin = file->start_time == AV_NOPTS_VALUE ? 0 : file->start_time / 1000;
    int status;
    while ((status = av_read_frame(file, packet)) >= 0) {
        if (packet->stream_index == index && packet->pts != AV_NOPTS_VALUE && packet->size > 0) {
            int64_t start = av_rescale_q(packet->pts, stream->time_base, ms) - origin;
            int64_t duration = av_rescale_q(packet->duration, stream->time_base, ms);
            if (!output(start, duration, packet->data, packet->size)) goto cleanup;
        }
        av_packet_unref(packet);
    }
    ok = status == AVERROR_EOF;
cleanup:
    av_packet_free(&packet);
    avformat_close_input(&file);
    return ok;
}
