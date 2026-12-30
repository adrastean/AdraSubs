#include <stdbool.h>
#include <stdint.h>

typedef struct MKVReader MKVReader;
MKVReader * _Nullable mkvOpen(const char * _Nonnull path, bool audio);
void mkvClose(MKVReader * _Nonnull reader);
int64_t mkvDuration(MKVReader * _Nonnull reader);
double mkvAspect(MKVReader * _Nonnull reader);

// The receiver owns the BGRA allocation and releases it after the image is displayed.
typedef void (^MKVImage)(uint8_t * _Nonnull bgra, int width, int height);
int64_t mkvFrame(MKVReader * _Nonnull reader, int64_t time, int direction, int maxWidth, MKVImage _Nonnull output);
int64_t mkvNextTime(MKVReader * _Nonnull reader);
bool mkvAudioSeek(MKVReader * _Nonnull reader, int64_t time);
int mkvAudio(MKVReader * _Nonnull reader, float * _Nonnull stereo, int samples);
typedef bool (^MKVPacket)(int64_t time, bool key);
bool mkvPackets(MKVReader * _Nonnull reader, MKVPacket _Nonnull output);

typedef void (^MKVTrack)(int index, const char * _Nonnull codec, const char * _Nonnull language,
                         const char * _Nonnull title);
bool mkvTracks(const char * _Nonnull path, MKVTrack _Nonnull output);
typedef bool (^MKVText)(int64_t start, int64_t duration, const uint8_t * _Nonnull bytes, int size);
bool mkvText(const char * _Nonnull path, int index, MKVText _Nonnull header, MKVText _Nonnull packet);
