#include "../Source/RMG-iOS/MobileSpectate.hpp"

#include <cassert>
#include <string>
#include <vector>
#include <zlib.h>

int main()
{
    using Result = MobileSpectateKeyframe::Result;
    MobileSpectateKeyframe chunks;
    std::vector<unsigned char> decoded;
    const std::string raw(8192, 'a');
    assert(chunks.append(50, 0, 2, raw.data(), 5, decoded) == Result::Pending);
    assert(chunks.append(50, 1, 2, raw.data() + 5, raw.size() - 5, decoded) == Result::Complete);
    assert(std::string(decoded.begin(), decoded.end()) == raw);

    uLongf compressedSize = compressBound(raw.size());
    std::string compressed(compressedSize, '\0');
    assert(compress2(reinterpret_cast<Bytef*>(compressed.data()), &compressedSize,
                     reinterpret_cast<const Bytef*>(raw.data()), raw.size(), 6) == Z_OK);
    compressed.resize(compressedSize);
    std::string packet = "RMGKZ1";
    for (int i = 0; i < 2; ++i) {
        packet.push_back(0); packet.push_back(0);
        packet.push_back(static_cast<char>(raw.size() >> 8)); packet.push_back(static_cast<char>(raw.size()));
    }
    packet += compressed;
    assert(chunks.append(99, 0, 1, packet.data(), packet.size(), decoded) == Result::Complete);
    assert(std::string(decoded.begin(), decoded.end()) == raw);
    std::string extra = packet + 'x';
    assert(chunks.append(99, 0, 1, extra.data(), extra.size(), decoded) == Result::Invalid);
    std::string partial = packet.substr(0, packet.size() - 1);
    assert(chunks.append(99, 0, 1, partial.data(), partial.size(), decoded) == Result::Invalid);
    packet[13] = 1;
    assert(chunks.append(99, 0, 1, packet.data(), packet.size(), decoded) == Result::Invalid);
    chunks.clear();
    assert(chunks.append(1, 1, 2, raw.data(), 5, decoded) == Result::Invalid);
    assert(chunks.append(1, 0, 2, raw.data(), 5, decoded) == Result::Pending);
    assert(chunks.append(1, 0, 2, raw.data(), 5, decoded) == Result::Invalid);
    assert(chunks.append(2, 1, 2, raw.data(), 5, decoded) == Result::Invalid);
    chunks.clear();
    const std::string oversized(1024 * 1024 + 1, 'x');
    assert(chunks.append(1, 0, 1, oversized.data(), oversized.size(), decoded) == Result::Invalid);
    assert(chunks.append(-1, 0, 1, raw.data(), raw.size(), decoded) == Result::Invalid);
    assert(chunks.append(1, 0, 4097, raw.data(), raw.size(), decoded) == Result::Invalid);
}
