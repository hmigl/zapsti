#include "webp_animation.h"

#include <algorithm>
#include <cstring>

#include "sticker_encoder.h"
#include "src/webp/decode.h"

namespace {

/** Of the frames decoded at once, unless a single one is larger. */
constexpr size_t kMaxPixelsAhead = 8'000'000;

/** Of the canvas, like for GIFs. Its size in bytes must also fit in 32 bits. */
constexpr uint64_t kMaxPixels = 50'000'000;

} // namespace

WebpAnimation::WebpAnimation(const WebPData &data) {
    // The demuxer accepts some files that the decoder doesn't.
    WebPBitstreamFeatures features;
    if (WebPGetFeatures(data.bytes, data.size, &features) != VP8_STATUS_OK) return;
    demuxer.reset(WebPDemux(&data));
    if (demuxer == nullptr) return;
    const uint32_t canvasWidth = WebPDemuxGetI(demuxer.get(), WEBP_FF_CANVAS_WIDTH);
    const uint32_t canvasHeight = WebPDemuxGetI(demuxer.get(), WEBP_FF_CANVAS_HEIGHT);
    if (static_cast<uint64_t>(canvasWidth) * canvasHeight > kMaxPixels) return;
    width = static_cast<int>(canvasWidth);
    height = static_cast<int>(canvasHeight);
    count = static_cast<int>(WebPDemuxGetI(demuxer.get(), WEBP_FF_FRAME_COUNT));
    canvas.resize(static_cast<size_t>(width) * height * 4);
}

void WebpAnimation::decodeAhead() {
    // The next frame depends on the last one.
    Frame last{};
    if (!frames.empty()) last = std::move(frames.back());
    start = position;
    frames.clear();
    size_t pixels = 0;
    WebPIterator iterator;
    while (start + static_cast<int>(frames.size()) < count && static_cast<int>(frames.size()) < threadCount() * 2
           && WebPDemuxGetFrame(demuxer.get(), start + static_cast<int>(frames.size()) + 1, &iterator)) {
        Frame frame{iterator.x_offset, iterator.y_offset, iterator.width, iterator.height};
        frame.isBlended = iterator.blend_method == WEBP_MUX_BLEND;
        frame.isDisposed = iterator.dispose_method == WEBP_MUX_DISPOSE_BACKGROUND;
        frame.data = iterator.fragment;
        const bool isOpaque = !iterator.has_alpha || !frame.isBlended;
        WebPDemuxReleaseIterator(&iterator);

        pixels += static_cast<size_t>(frame.width) * frame.height;
        if (!frames.empty() && pixels > kMaxPixelsAhead) break;
        const auto isWhole = [&](const Frame &f) { return f.width == width && f.height == height; };
        const Frame &previous = frames.empty() ? last : frames.back();
        frame.isKey = start + frames.size() == 0 || (isOpaque && isWhole(frame))
                      || (previous.isDisposed && (isWhole(previous) || previous.isKey));
        frames.push_back(std::move(frame));
    }
    parallelFor(static_cast<int>(frames.size()), [&](int i) {
        Frame &frame = frames[i];
        WebPDecoderConfig config;
        if (!WebPInitDecoderConfig(&config)) return;
        frame.pixels.resize(static_cast<size_t>(frame.width) * frame.height * 4);
        config.output.colorspace = MODE_rgbA; // Premultiplied
        config.output.is_external_memory = 1;
        config.output.u.RGBA = {frame.pixels.data(), frame.width * 4, frame.pixels.size()};
        if (WebPDecode(frame.data.bytes, frame.data.size, &config) != VP8_STATUS_OK) frame.pixels.clear();
    });
}

const uint8_t *WebpAnimation::next() {
    if (position >= count) return nullptr;
    if (position > 0) {
        const Frame &last = frames[position - 1 - start];
        for (int y = last.y; last.isDisposed && y < last.y + last.height; y++) {
            memset(&canvas[(static_cast<size_t>(y) * width + last.x) * 4], 0, last.width * 4);
        }
    }
    if (position == start + static_cast<int>(frames.size())) decodeAhead();
    if (frames.empty() || frames[position - start].pixels.empty()) {
        count = 0;
        return nullptr;
    }
    const Frame &frame = frames[position++ - start];
    if (frame.isKey) std::fill(canvas.begin(), canvas.end(), 0);
    for (int y = 0; y < frame.height; y++) {
        const uint8_t *from = &frame.pixels[static_cast<size_t>(y) * frame.width * 4];
        uint8_t *to = &canvas[(static_cast<size_t>(frame.y + y) * width + frame.x) * 4];
        if (frame.isKey || !frame.isBlended) {
            memcpy(to, from, frame.width * 4);
            continue;
        }
        for (int x = 0; x < frame.width; x++, from += 4, to += 4) {
            const int visible = 256 - from[3];
            for (int c = 0; c < 4; c++) to[c] = static_cast<uint8_t>(from[c] + (to[c] * visible >> 8));
        }
    }
    return canvas.data();
}
