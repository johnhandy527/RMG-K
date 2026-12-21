#include "../Source/RMG-iOS/KailleraRooms.hpp"
#include "../Source/n02/kcore/kaillera_compatibility.h"
#include <cassert>

int main()
{
    KailleraRoom room{"Game", "RMG-K [Interpreter]", "Host", "1/4", 0};
    assert(roomCompatibility(room, "Game", "RMG-K [Interpreter]") == KailleraRoomCompatibility::Compatible);
    assert(roomCompatibility(room, "", "RMG-K [Interpreter]") == KailleraRoomCompatibility::NoROM);
    assert(roomCompatibility(room, "Game", "other") == KailleraRoomCompatibility::DifferentBuild);
    assert(roomCompatibility(room, "Other game", "RMG-K [Interpreter]") == KailleraRoomCompatibility::DifferentROM);
    // Standard mode keeps the existing filter. SupraClient mode only offers
    // confirmation for a matching game in a waiting room with an external label.
    KailleraRoom external{"Game", "External N64 emulator", "Host", "1/4", 0};
    assert(roomCompatibility(external, "Game", room.emulator) == KailleraRoomCompatibility::DifferentBuild);
    assert(roomCompatibility(external, "Game", room.emulator, 3) == KailleraRoomCompatibility::ConfirmExternal);
    assert(roomCompatibility(external, "Other game", room.emulator, 3) == KailleraRoomCompatibility::DifferentBuild);
    assert(roomCompatibility(external, "", room.emulator, 3) == KailleraRoomCompatibility::NoROM);
    external.status = 1;
    assert(roomCompatibility(external, "Game", room.emulator, 3) == KailleraRoomCompatibility::DifferentBuild);
    room.emulator = "RMG-K different [Interpreter]";
    assert(roomCompatibility(room, "Game", "RMG-K local [Interpreter]", 3) == KailleraRoomCompatibility::DifferentBuild);
    assert(!kailleraCanConfirmExternalRoom(3, "RMG-K different"));
    assert(!kailleraCanConfirmExternalRoom(3, ""));
    static_assert(!kailleraCanConfirmExternalRoom(3, "RMG-K"));
    static_assert(!kailleraCanConfirmExternalRoom(3, "RMG-K "));
    static_assert(!kailleraCanConfirmExternalRoom(3, " [Interpreter]"));
    static_assert(!kailleraCanConfirmExternalRoom(3, "Other [Interpreter]"));
    static_assert(kailleraCanConfirmExternalRoom(3, "RMG-KX"));
    static_assert(kailleraCanConfirmExternalRoom(3, "Other [Interpreter] extra"));
    static_assert(!kailleraCanConfirmExternalRoom(0, "External"));
    static_assert(kailleraConnectionType(0) == 1);
    static_assert(kailleraConnectionType(1) == 1);
    static_assert(kailleraConnectionType(3) == 3);
    static_assert(kailleraConnectionType(6) == 6);
    static_assert(kailleraConnectionType(-1) == 1 && kailleraConnectionType(7) == 1);

    assert(validRoomChat("hello"));
    assert(validRoomChat(std::string(127, 'a')));
    assert(!validRoomChat("") && !validRoomChat(std::string(128, 'a')));
    assert(!validRoomChat(std::string("a\0b", 3)));
}
