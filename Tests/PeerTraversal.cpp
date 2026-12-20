#include "../Source/RMG-iOS/PeerTraversal.hpp"
#include "../Source/n02/peer_identity.h"

#include <cassert>
#include <string>
#include <vector>

int main()
{
    std::vector<std::string> hostPackets, guestPackets, punches, connects;
    std::string savedCode, savedToken;
    PeerTraversal host(
        [&](const auto& s) { hostPackets.push_back(s); },
        [&](const auto& ip, int port, const auto& token) { punches.push_back(ip + ":" + std::to_string(port) + "/" + token); },
        [&](const auto&, int) { return true; },
        [&](const auto& code, const auto& token) { savedCode = code; savedToken = token; });
    PeerTraversal guest(
        [&](const auto& s) { guestPackets.push_back(s); },
        [&](const auto& ip, int port, const auto& token) { punches.push_back(ip + ":" + std::to_string(port) + "/" + token); },
        [&](const auto& ip, int port) { connects.push_back(ip + ":" + std::to_string(port)); return true; },
        [](const auto&, const auto&) {});

    assert(peer_identity::matches(peer_identity::message("v1"), "v1"));
    assert(!peer_identity::matches(peer_identity::message("v1"), "v2"));
    assert(!peer_identity::matches("RMGK:MODE:STD", "v1"));
    assert(PeerTraversal::normalizeCode("abc-003") == "ABC@3");
    assert(PeerTraversal::normalizeCode("AB@3").empty());
    assert(PeerTraversal::normalizeCode("ABC@9999").empty());
    host.host("", "", 1);
    assert(hostPackets.back() == "N02TRAV1|CLAIM|AUTO");
    host.receive("N02TRAV1|CLAIMOK|ABC@3|owner", 2);
    assert(savedCode == "ABC@3" && savedToken == "owner");
    assert(hostPackets[hostPackets.size()-2] == "N02TRAV1|CLAIMACK|owner");
    assert(hostPackets.back() == "N02TRAV1|HOSTOPEN|owner");
    host.receive("N02TRAV1|HOSTOK|ABC@3|live|127.0.0.1|5000", 3);
    assert(host.isOpen());
    assert(guest.join("abc3", 4));
    assert(guestPackets.back().rfind("N02TRAV1|JOIN|ABC@3|", 0) == 0);
    host.receive("N02TRAV1|PEER|wrong|127.0.0.1|5001", 5);
    assert(punches.empty());
    host.receive("N02TRAV1|PEER|live|127.0.0.1|5001", 5);
    guest.receive("N02TRAV1|HOST|live|127.0.0.1|5000", 5);
    assert(punches.size() == 2 && connects.back() == "127.0.0.1:5000");
    guest.tick(1006, false);
    assert(connects.size() == 2);
    host.tick(1006, true);
    assert(hostPackets.back() == "N02TRAV1|HOSTCLOSE|owner");
    host.tick(1007, false);
    assert(hostPackets.back() == "N02TRAV1|HOSTOPEN|owner");
    guest.tick(15005, false);
    assert(!guest.error().empty());
    host.receive("N02TRAV1|ERR|NOAUTH", 1008);
    assert(savedCode.empty() && savedToken.empty());
    host.tick(1008, false);
    assert(hostPackets.back() == "N02TRAV1|CLAIM|AUTO");
}
