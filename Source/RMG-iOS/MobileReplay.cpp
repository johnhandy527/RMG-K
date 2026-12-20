#include "MobileReplay.hpp"

#include <array>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <system_error>

bool readMobileReplayInfo(const std::filesystem::path& path, MobileReplayInfo& info)
{
    info = {};
    std::error_code error;
    const auto size = std::filesystem::file_size(path, error);
    constexpr std::uintmax_t maxReplayBytes = 64u * 1024u * 1024u;
    if (error || size < 272 || size > maxReplayBytes) return false;

    std::ifstream file(path, std::ios::binary);
    std::array<char, 272> header{};
    if (!file.read(header.data(), header.size())) return false;
    const bool krc1 = std::memcmp(header.data(), "KRC1", 4) == 0;
    if (!krc1 && std::memcmp(header.data(), "KRC0", 4) != 0) return false;
    if (krc1 && size < 400) return false;

    // The last byte of KRC1's emulator field is a flags byte.
    const auto field = [&header](std::size_t offset, std::size_t length) {
        const char* begin = header.data() + offset;
        const void* end = std::memchr(begin, 0, length);
        return std::string(begin, end ? static_cast<const char*>(end) : begin + length);
    };
    info.emulator = field(4, 127);
    info.game = field(132, 128);
    std::int32_t player = 0, players = 0;
    std::memcpy(&player, header.data() + 264, sizeof(player));
    std::memcpy(&players, header.data() + 268, sizeof(players));
    if (info.game.empty() || players < 1 || players > 4 || player < 1 || player > players)
    {
        info = {};
        return false;
    }
    info.player = player;
    info.players = players;
    return true;
}
