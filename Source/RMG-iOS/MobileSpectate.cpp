#include "MobileSpectate.hpp"

#include <cstring>
#include <limits>
#include <zlib.h>

namespace
{
constexpr std::size_t MaxRaw = 24u * 1024 * 1024;
constexpr std::size_t MaxEncoded = MaxRaw + 10;
constexpr std::size_t MaxChunk = 1024u * 1024;
constexpr int MaxChunks = 4096;
constexpr char Magic[] = "RMGKZ1";

std::uint32_t readBE(const unsigned char* p)
{
    return (std::uint32_t(p[0]) << 24) | (std::uint32_t(p[1]) << 16) |
           (std::uint32_t(p[2]) << 8) | p[3];
}

bool decode(const std::vector<unsigned char>& data, std::vector<unsigned char>& out)
{
    out.clear();
    if (data.empty()) return false;
    if (data.size() < 6 || std::memcmp(data.data(), Magic, 6) != 0)
    {
        if (data.size() > MaxRaw) return false;
        out = data;
        return true;
    }
    if (data.size() <= 14) return false;
    const auto expected = readBE(data.data() + 6);
    if (!expected || expected > MaxRaw || expected != readBE(data.data() + 10)) return false;
    out.resize(expected);
    z_stream stream{};
    if (inflateInit(&stream) != Z_OK) { out.clear(); return false; }
    stream.next_in = const_cast<Bytef*>(data.data() + 14);
    stream.avail_in = static_cast<uInt>(data.size() - 14);
    stream.next_out = out.data();
    stream.avail_out = static_cast<uInt>(out.size());
    const int result = inflate(&stream, Z_FINISH);
    const bool ok = result == Z_STREAM_END && stream.avail_in == 0 && stream.avail_out == 0;
    inflateEnd(&stream);
    if (!ok) out.clear();
    return ok;
}
}

void MobileSpectateKeyframe::clear()
{
    frame_ = -1; count_ = next_ = 0; encoded_.clear();
}

MobileSpectateKeyframe::Result MobileSpectateKeyframe::append(
    int frame, int index, int count, const void* data, std::size_t size,
    std::vector<unsigned char>& decoded)
{
    decoded.clear();
    if (frame < 0 || count <= 0 || count > MaxChunks || index < 0 || index >= count ||
        !data || size == 0 || size > MaxChunk || (next_ == 0 && index != 0))
        return Result::Invalid;
    if (next_ == 0) { frame_ = frame; count_ = count; }
    if (frame_ != frame || count_ != count || next_ != index || size > MaxEncoded - encoded_.size())
        return Result::Invalid;
    const auto* bytes = static_cast<const unsigned char*>(data);
    encoded_.insert(encoded_.end(), bytes, bytes + size);
    ++next_;
    if (next_ != count_) return Result::Pending;
    const bool ok = decode(encoded_, decoded);
    clear();
    return ok ? Result::Complete : Result::Invalid;
}
