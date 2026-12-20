#pragma once

#include <cstdint>
#include <filesystem>
#include <string>

// Same pre-match settings as the desktop rollback lobby.
std::uint64_t lobbyManifestHash(const std::string& manifest);
bool lobbyBuildManifest(const std::filesystem::path& rom, std::string& manifest);
bool lobbyApplyManifest(const std::string& manifest, const std::string& romMd5);
