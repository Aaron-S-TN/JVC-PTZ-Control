// The parts of the NDI library's interface that this app uses, laid out as the library expects.
// The library itself isn't included: the app loads the one that NDI Tools installs.
// NDI is a registered trademark of Vizrt NDI AB. https://ndi.video

#ifndef NDITypes_h
#define NDITypes_h

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    const char *name;
    const char *address;
} NDISourceInfo;

typedef struct {
    bool showLocalSources;
    const char *groups;
    const char *extraAddresses;
} NDIFinderSettings;

typedef struct {
    NDISourceInfo source;
    int32_t colorFormat;
    int32_t bandwidth;
    bool allowFields;
    const char *receiverName;
} NDIReceiverSettings;

typedef struct {
    int32_t width;
    int32_t height;
    uint32_t pixelFormat;
    int32_t frameRateTop;
    int32_t frameRateBottom;
    float aspectRatio;
    int32_t fieldType;
    int64_t timecode;
    uint8_t *data;
    int32_t bytesPerRow;
    const char *metadata;
    int64_t timestamp;
} NDIVideoFrame;

#endif
