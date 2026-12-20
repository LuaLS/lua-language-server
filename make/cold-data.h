#pragma once
#include <cstddef>
#include <cstdint>
#include <span>

namespace cold_data {
using Bytes = std::span<const std::uint8_t>;

Bytes positions(Bytes data, std::size_t stride, bool restore);
Bytes compress(Bytes data, std::size_t stride);
Bytes decompress(Bytes data, std::size_t size, std::size_t stride);
}
