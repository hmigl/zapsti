#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

/** Decodes the frames of a GIF one after the other. */
class Gif {
public:
    struct Image {
        int x, y, width, height;
        bool isInterlaced;
        int disposal;
        /** -1 if there is none. */
        int transparent;
        /** In milliseconds. */
        int duration;
        /** Positions in the file. */
        size_t palette, data;
        int paletteSize;
    };

    /** Returns false if it isn't a GIF with at least one frame. The frames of incomplete files are kept. */
    bool parse(std::vector<uint8_t> bytes);

    int width = 0, height = 0;
    std::vector<Image> images;

    /** Returns the RGBA pixels of the next frame, valid until the next call, or null after the last one. */
    const uint8_t *next();

private:
    std::vector<uint8_t> file;
    std::vector<uint8_t> canvas, previous;
    size_t position = 0;

    struct Indices {
        std::vector<uint8_t> pixels;
        /** How many of them could be decoded. */
        size_t count;
    };

    /** Those of the images from [start] on, decoded ahead. */
    std::vector<Indices> decoded;
    size_t start = 0;

    void decodeAhead();

    /** Returns how many of the [indices] of [image] could be decoded. */
    size_t decode(const Image &image, std::vector<uint8_t> &indices) const;

    void draw(const Image &image, const std::vector<uint8_t> &indices, size_t count);
};
