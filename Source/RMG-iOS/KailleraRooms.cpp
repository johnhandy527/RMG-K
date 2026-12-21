#include "KailleraRooms.hpp"
#include "../n02/kcore/kaillera_compatibility.h"

KailleraRoomCompatibility roomCompatibility(const KailleraRoom& room, std::string_view game,
                                             std::string_view emulator, int connectionPreset)
{
    if (game.empty()) return KailleraRoomCompatibility::NoROM;
    if (room.emulator != emulator)
    {
        if (room.status == 0 && room.name == game && kailleraCanConfirmExternalRoom(connectionPreset, room.emulator))
            return KailleraRoomCompatibility::ConfirmExternal;
        return KailleraRoomCompatibility::DifferentBuild;
    }
    if (room.name != game) return KailleraRoomCompatibility::DifferentROM;
    return KailleraRoomCompatibility::Compatible;
}

bool validRoomChat(std::string_view message)
{
    return !message.empty() && message.size() <= 127 && message.find('\0') == message.npos;
}
