#include "../Source/RMG-iOS/LobbySync.hpp"
#include <cassert>
#include <cstdint>
#include <string>
#include <utility>
#include <vector>

int main()
{
    const std::string manifest(2400, 'X');
    std::vector<std::pair<std::uint64_t, std::string>> toGuest, toHost;
    bool guestApplied = false, hostApplied = false;
    LobbySync host(1, 1, {1, 2}, manifest,
        [&](auto id, const auto& p) { toGuest.emplace_back(id, p); },
        [&](const auto& m) { hostApplied = m == manifest; return hostApplied; }, 1);
    LobbySync guest(2, 1, {1, 2}, {},
        [&](auto id, const auto& p) { toHost.emplace_back(id, p); },
        [&](const auto& m) { guestApplied = m == manifest; return guestApplied; }, 1);
    host.tick(1);
    assert(toGuest.size() == 3);
    guest.receive(1, toGuest[2].second);
    guest.receive(1, toGuest[0].second);
    assert(!guest.done());
    guest.receive(9, toGuest[1].second); // other peers cannot supply the host's settings
    assert(!guest.done());
    guest.receive(1, toGuest[1].second);
    assert(guest.done() && guestApplied && toHost.size() == 8);
    host.receive(2, toHost[0].second);
    host.tick(2);
    assert(host.done() && hostApplied);

    // Desktop wire format: RMGK/manifest header for host 1 and "fixture".
    const unsigned char bytes[] = {0x52,0x4d,0x47,0x4b,0x06,0,0,0,0,0,0,0,1,
        0x64,0xa8,0x84,0x55,0x76,0xca,0x61,0x73,0x66,0x69,0x78,0x74,0x75,0x72,0x65};
    std::string desktop(reinterpret_cast<const char*>(bytes), sizeof(bytes));
    bool decoded = false;
    LobbySync interop(2, 1, {1, 2}, {}, [](auto, const auto&) {},
        [&](const auto& m) { decoded = m == "fixture"; return decoded; }, 0);
    interop.receive(1, desktop);
    assert(interop.done() && decoded);
    desktop.back() ^= 1;
    LobbySync corrupted(2, 1, {1, 2}, {}, [](auto, const auto&) {}, [](const auto&) { return true; }, 0);
    corrupted.receive(1, desktop);
    assert(!corrupted.done() && !corrupted.error().empty());

    LobbySync timeout(2, 1, {1, 2}, {}, [](auto, const auto&) {}, [](const auto&) { return true; }, 10);
    timeout.tick(10010);
    assert(!timeout.done() && !timeout.error().empty());
}
