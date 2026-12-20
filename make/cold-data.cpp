#include "cold-data.h"
#include <cstring>
#include <vector>
#include <windows.h>
#include <compressapi.h>

namespace cold_data {
namespace {
constexpr size_t minSize = 1024;
constexpr size_t maxSize = 512 * 1024;

struct Codec {
    COMPRESSOR_HANDLE encoder{};
    DECOMPRESSOR_HANDLE decoder{};
    std::vector<uint8_t> plain;
    std::vector<uint8_t> packed;

    Codec() {
        CreateCompressor(COMPRESS_ALGORITHM_XPRESS, nullptr, &encoder);
        CreateDecompressor(COMPRESS_ALGORITHM_XPRESS, nullptr, &decoder);
    }
    ~Codec() {
        if (encoder) CloseCompressor(encoder);
        if (decoder) CloseDecompressor(decoder);
    }
};

Codec& codec() {
    static thread_local Codec instance;
    return instance;
}

bool validLayout(size_t size, size_t stride) {
    return size >= minSize && size <= maxSize && (!stride || ((stride == 4 || stride == 8) && size % stride == 0));
}

void undoDelta(uint8_t* bytes, size_t size, size_t stride) {
    for (size_t i = stride; i < size; ++i) bytes[i] += bytes[i - stride];
}
}

Bytes positions(Bytes data, size_t stride, bool restore) {
    const auto size = data.size();
    if (!stride || !validLayout(size, stride)) return {};
    auto& work = codec();
    if (work.plain.size() < size) work.plain.resize(size);
    auto bytes = work.plain.data();
    if (restore) {
        std::memcpy(bytes, data.data(), size);
        undoDelta(bytes, size, stride);
    } else {
        std::memcpy(bytes, data.data(), stride);
        for (size_t i = stride; i < size; ++i) bytes[i] = static_cast<uint8_t>(data[i] - data[i - stride]);
    }
    return { bytes, size };
}

Bytes compress(Bytes data, size_t stride) {
    const auto size = data.size();
    if (!validLayout(size, stride)) return {};
    auto& work = codec();
    if (!work.encoder || !work.decoder) return {};
    if (stride) data = positions(data, stride, false);
    const auto limit = size * 7 / 8;
    if (work.packed.size() < limit) work.packed.resize(limit);
    size_t written;
    if (!Compress(work.encoder, const_cast<uint8_t*>(data.data()), size, work.packed.data(), limit, &written)) return {};
    return { work.packed.data(), written };
}

Bytes decompress(Bytes data, size_t size, size_t stride) {
    if (!validLayout(size, stride) || data.size() > size) return {};
    auto& work = codec();
    if (!work.decoder) return {};
    if (work.plain.size() < size) work.plain.resize(size);
    auto bytes = work.plain.data();
    size_t written;
    if (!Decompress(work.decoder, const_cast<uint8_t*>(data.data()), data.size(), bytes, size, &written) || written != size) return {};
    if (stride) undoDelta(bytes, size, stride);
    return { bytes, size };
}
}
