#include <stdbool.h>
#include <stdint.h>
#include "MKVReader.h"

// Pixels are valid only for the duration of the callback. A clear event has no pixels.
typedef bool (^PGSFrame)(int64_t start, int64_t duration, int64_t total,
                         const uint8_t * _Nullable pixels, int width, int height,
                         const uint32_t * _Nullable original);
bool readPGS(const char * _Nonnull path, int stream, PGSFrame _Nonnull frame);
