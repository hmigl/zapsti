#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <vector>

#include "src/webp/demux.h"

/**
 * Decodes the frames of a WebP one after the other. The result is the same as that of WebPAnimDecoder, but it's faster
 * as the frames are decoded on several threads, before they are drawn over each other.
 */
class WebpAnimation {
public:
    /** [data] must stay valid. */
    explicit WebpAnimation(const WebPData &data);

    /** 0 if it can't be read, or is too large. */
    int width = 0, height = 0;

    /**
     * Returns the premultiplied RGBA pixels of the next frame, valid until the next call, or null after the last one or
     * if it's damaged.
     */
    const uint8_t *next();

private:
    struct Frame {
        int x, y, width, height;
        /** Whether it replaces all that was there before. */
        bool isKey;
        bool isBlended;
        /** Whether its area is cleared before the next frame. */
        bool isDisposed;
        WebPData data;
        /** Empty if it's damaged. */
        std::vector<uint8_t> pixels;
    };

    std::unique_ptr<WebPDemuxer, decltype(&WebPDemuxDelete)> demuxer{nullptr, WebPDemuxDelete};
    std::vector<uint8_t> canvas;
    /** Those decoded ahead. The first one is number [start]. */
    std::vector<Frame> frames;
    int count = 0, start = 0, position = 0;

    void decodeAhead();
};
