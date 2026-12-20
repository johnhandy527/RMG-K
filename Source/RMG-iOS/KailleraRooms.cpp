#include "KailleraRooms.hpp"

KailleraRoomCompatibility roomCompatibility(const KailleraRoom& room, std::string_view game,
                                             std::string_view emulator)
{
    if (game.empty()) return KailleraRoomCompatibility::NoROM;
    if (room.emulator != emulator) return KailleraRoomCompatibility::DifferentBuild;
    if (room.name != game) return KailleraRoomCompatibility::DifferentROM;
    return KailleraRoomCompatibility::Compatible;
}

bool validRoomChat(std::string_view message)
{
    return !message.empty() && message.size() <= 127 && message.find('\0') == message.npos;
}
