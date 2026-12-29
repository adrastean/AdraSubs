#include "PGS.h"
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <stdlib.h>

static bool render(const AVSubtitleRect *rect, int64_t start, int64_t duration,
                   int64_t total, PGSFrame frame) {
    if (!rect || rect->type != SUBTITLE_BITMAP || !rect->data[0] || !rect->data[1] ||
        rect->w <= 0 || rect->h <= 0 || rect->w > 8192 || rect->h > 8192 ||
        rect->linesize[0] < rect->w) return false;

    // Flatten the alpha channel on black, leaving a margin around the lettering.
    const int margin = 20;
    int width = rect->w + 2 * margin, height = rect->h + 2 * margin;
    uint8_t *pixels = calloc(width, height);
    uint32_t *original = calloc((size_t)width * height, sizeof(uint32_t));
    if (!pixels || !original) {
        free(pixels);
        free(original);
        return false;
    }
    const uint32_t *palette = (const uint32_t *)rect->data[1];
    for (int y = 0; y < rect->h; y++) {
        const uint8_t *row = rect->data[0] + (size_t)y * rect->linesize[0];
        uint8_t *dest = pixels + (y + margin) * width + margin;
        for (int x = 0; x < rect->w; x++) {
            uint32_t color = palette[row[x]];
            original[(y + margin) * width + x + margin] = color;
            unsigned light = 77 * ((color >> 16) & 255) + 150 * ((color >> 8) & 255) + 29 * (color & 255);
            dest[x] = (light * (color >> 24)) / (255 * 256);
        }
    }
    bool ok = frame(start, duration, total, pixels, width, height, original);
    free(original);
    free(pixels);
    return ok;
}

bool readPGS(const char *path, int index, PGSFrame frame) {
    AVFormatContext *format = NULL;
    AVCodecContext *decoder = NULL;
    AVPacket *packet = av_packet_alloc();
    AVDictionary *options = NULL;
    bool success = false;
    av_dict_set(&options, "protocol_whitelist", "file", 0);
    const AVInputFormat *mkv = av_find_input_format("matroska");
    if (!packet || !mkv || avformat_open_input(&format, path, mkv, &options) < 0 ||
        index < 0 || (unsigned)index >= format->nb_streams) goto cleanup;
    AVStream *stream = format->streams[index];
    if (stream->codecpar->codec_id != AV_CODEC_ID_HDMV_PGS_SUBTITLE) goto cleanup;
    const AVCodec *codec = avcodec_find_decoder(AV_CODEC_ID_HDMV_PGS_SUBTITLE);
    if (!codec || !(decoder = avcodec_alloc_context3(codec)) ||
        avcodec_parameters_to_context(decoder, stream->codecpar) < 0) goto cleanup;
    decoder->pkt_timebase = stream->time_base;
    if (avcodec_open2(decoder, codec, NULL) < 0) goto cleanup;

    const AVRational ms = {1, 1000};
    int64_t origin = format->start_time == AV_NOPTS_VALUE ? 0 : format->start_time / 1000;
    int64_t total = format->duration > 0 ? format->duration / 1000 : 0;
    int result;
    while ((result = av_read_frame(format, packet)) >= 0) {
        if (packet->stream_index == index && packet->pts != AV_NOPTS_VALUE) {
            AVSubtitle subtitle = {0};
            int available = 0;
            int decoded = avcodec_decode_subtitle2(decoder, &subtitle, &available, packet);
            bool ok = decoded >= 0;
            if (ok && available) {
                int64_t start = av_rescale_q(packet->pts, stream->time_base, ms) - origin;
                int64_t duration = av_rescale_q(packet->duration, stream->time_base, ms);
                if (!subtitle.num_rects) ok = frame(start, 0, total, NULL, 0, 0, NULL);
                for (unsigned i = 0; ok && i < subtitle.num_rects; i++) {
                    ok = render(subtitle.rects[i], start, duration, total, frame);
                }
            }
            avsubtitle_free(&subtitle);
            if (!ok) goto cleanup;
        }
        av_packet_unref(packet);
    }
    success = result == AVERROR_EOF;
cleanup:
    av_dict_free(&options);
    av_packet_free(&packet);
    avcodec_free_context(&decoder);
    avformat_close_input(&format);
    return success;
}
