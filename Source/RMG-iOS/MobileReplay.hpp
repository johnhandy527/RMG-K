#pragma once

#include <filesystem>
#include <string>

struct MobileReplayInfo
{
    std::string game;
    std::string emulator;
    int player = 0;
    int players = 0;
};

// Read bounded metadata before passing a local recording to n02's playback loader.
bool readMobileReplayInfo(const std::filesystem::path& path, MobileReplayInfo& info);
