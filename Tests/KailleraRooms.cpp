#include "../Source/RMG-iOS/KailleraRooms.hpp"
#include <cassert>

int main()
{
    KailleraRoom room{"Game", "RMG-K [Interpreter]", "Host", "1/4", 0};
    assert(roomCompatibility(room, "Game", "RMG-K [Interpreter]") == KailleraRoomCompatibility::Compatible);
    assert(roomCompatibility(room, "", "RMG-K [Interpreter]") == KailleraRoomCompatibility::NoROM);
    assert(roomCompatibility(room, "Game", "other") == KailleraRoomCompatibility::DifferentBuild);
    assert(roomCompatibility(room, "Other game", "RMG-K [Interpreter]") == KailleraRoomCompatibility::DifferentROM);
    assert(validRoomChat("hello"));
    assert(validRoomChat(std::string(127, 'a')));
    assert(!validRoomChat("") && !validRoomChat(std::string(128, 'a')));
    assert(!validRoomChat(std::string("a\0b", 3)));
}
