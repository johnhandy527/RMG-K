#include "LobbyManifest.hpp"

#include <RMG-Core/Cheats.hpp>
#include <RMG-Core/GameOptions.hpp>
#include <RMG-Core/NetplaySave.hpp>
#include <RMG-Core/RomSettings.hpp>
#include <zlib.h>

#include <cstring>
#include <optional>
#include <vector>

namespace
{
constexpr std::uint32_t Cheats = 1, Save = 2, Options = 4, RomSettings = 8;
constexpr std::size_t maxSaveBytes = 256 * 1024;

void append32(std::string& out, std::uint32_t value)
{
    for (int i = 0; i < 4; ++i) out.push_back(static_cast<char>(value >> (i * 8)));
}

bool read32(const std::string& in, std::size_t& pos, std::uint32_t& value)
{
    if (pos > in.size() || in.size() - pos < 4) return false;
    value = 0;
    for (int i = 0; i < 4; ++i) value |= std::uint32_t(static_cast<unsigned char>(in[pos++])) << (i * 8);
    return true;
}

bool section(const std::string& in, std::size_t& pos, std::string& out)
{
    std::uint32_t size = 0;
    if (!read32(in, pos, size) || size > in.size() - pos) return false;
    out.assign(in.data() + pos, size);
    pos += size;
    return true;
}

bool unpackSave(const std::string& packed, std::string& raw)
{
    if (packed.size() < 4) return false;
    const auto* p = reinterpret_cast<const unsigned char*>(packed.data());
    const std::uint32_t size = (std::uint32_t(p[0]) << 24) | (std::uint32_t(p[1]) << 16) |
        (std::uint32_t(p[2]) << 8) | p[3];
    if (size > maxSaveBytes) return false;
    raw.resize(size);
    uLongf resultSize = size;
    const int result = uncompress(reinterpret_cast<Bytef*>(raw.data()), &resultSize,
        p + 4, static_cast<uLong>(packed.size() - 4));
    return result == Z_OK && resultSize == size;
}
}

std::uint64_t lobbyManifestHash(const std::string& manifest)
{
    std::uint64_t value = 1469598103934665603ull;
    for (unsigned char c : manifest) { value ^= c; value *= 1099511628211ull; }
    return value;
}

bool lobbyBuildManifest(const std::filesystem::path& rom, std::string& manifest)
{
    std::vector<CoreCheat> cheats;
    std::string cheatData;
    std::optional<CoreNetplayRomSettings> settings;
    if (!CoreGetEnabledNetplayCheats(rom, cheats) || !CoreSerializeNetplayCheats(cheats, cheatData) ||
        !CoreGetHostNetplayRomSettings(rom, settings)) return false;
    const std::string settingsData = settings ? CoreSerializeNetplayRomSettings(*settings) : std::string();
    manifest.assign("RMGKPMAN", 8);
    append32(manifest, 1);
    append32(manifest, Cheats | (settings ? RomSettings : 0));
    append32(manifest, static_cast<std::uint32_t>(cheatData.size()));
    manifest += cheatData;
    if (settings) { append32(manifest, static_cast<std::uint32_t>(settingsData.size())); manifest += settingsData; }
    return true;
}

bool lobbyApplyManifest(const std::string& manifest, const std::string& romMd5)
{
    std::size_t pos = 8;
    std::uint32_t version = 0, mask = 0;
    std::string data;
    std::vector<CoreCheat> cheats;
    if (manifest.size() < 8 || std::memcmp(manifest.data(), "RMGKPMAN", 8) != 0 ||
        !read32(manifest, pos, version) || version != 1 || !read32(manifest, pos, mask) ||
        (mask & ~(Cheats | Save | Options | RomSettings)) || !section(manifest, pos, data) ||
        !CoreDeserializeNetplayCheats(data, cheats)) return false;

    CoreNetplaySaveData save;
    if (mask & Save)
    {
        std::string raw;
        if (!section(manifest, pos, data) || !unpackSave(data, raw) || !CoreDeserializeNetplaySaveData(raw, save)) return false;
    }
    CoreNetplayGameOptions options;
    if (mask & Options)
    {
        if (!section(manifest, pos, data) || !CoreDeserializeNetplayGameOptions(data, options) || options.IsEmpty() ||
            (!romMd5.empty() && !CoreResolveNetplayGameOptions(romMd5, options, false))) return false;
    }
    std::optional<CoreNetplayRomSettings> settings;
    if (mask & RomSettings)
    {
        CoreNetplayRomSettings parsed;
        if (!section(manifest, pos, data) || !CoreDeserializeNetplayRomSettings(data, parsed)) return false;
        settings = parsed;
    }
    if (pos != manifest.size() || !CoreSetNetplayCheats(cheats)) return false;
    CoreSetNetplaySaveData(save);
    CoreSetNetplayGameOptions(options);
    CoreSetNetplayRomSettings(settings);
    return true;
}
