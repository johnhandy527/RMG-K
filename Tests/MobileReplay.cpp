#include "../Source/RMG-iOS/MobileReplay.hpp"

#include <cassert>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>

int main()
{
    const auto path = std::filesystem::temp_directory_path() / "rmgk-mobile-replay-test.krec";
    std::string header(400, '\0');
    header.replace(0, 4, "KRC1");
    header.replace(4, 7, "RMG-K 1");
    header.replace(132, 4, "Game");
    int player = 1, players = 2;
    std::memcpy(header.data() + 264, &player, 4);
    std::memcpy(header.data() + 268, &players, 4);
    auto write = [&] { std::ofstream out(path, std::ios::binary | std::ios::trunc); out.write(header.data(), header.size()); };
    MobileReplayInfo info;
    write();
    assert(readMobileReplayInfo(path, info));
    assert(info.game == "Game" && info.emulator == "RMG-K 1" && info.player == 1 && info.players == 2);
    header.replace(0, 4, "BAD!"); write();
    assert(!readMobileReplayInfo(path, info));
    header.replace(0, 4, "KRC1"); players = 5;
    std::memcpy(header.data() + 268, &players, 4); write();
    assert(!readMobileReplayInfo(path, info));
    players = 2; player = 0;
    std::memcpy(header.data() + 264, &player, 4);
    std::memcpy(header.data() + 268, &players, 4); write();
    assert(!readMobileReplayInfo(path, info));
    header.resize(272); header.replace(0, 4, "KRC1"); write();
    assert(!readMobileReplayInfo(path, info));
    player = 1; std::memcpy(header.data() + 264, &player, 4);
    header.replace(0, 4, "KRC0"); write();
    assert(readMobileReplayInfo(path, info));
    std::filesystem::resize_file(path, 64u * 1024u * 1024u + 1u);
    assert(!readMobileReplayInfo(path, info));
    std::filesystem::remove(path);
}
