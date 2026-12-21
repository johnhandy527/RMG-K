#pragma once

#include <string>
#include <string_view>

struct KailleraRoom
{
    std::string name;
    std::string emulator;
    std::string owner;
    std::string players;
    int status = -1;
};

enum class KailleraRoomCompatibility { Compatible, NoROM, DifferentBuild, DifferentROM, ConfirmExternal };

KailleraRoomCompatibility roomCompatibility(const KailleraRoom& room, std::string_view game,
                                             std::string_view emulator, int connectionPreset = 0);
bool validRoomChat(std::string_view message);
