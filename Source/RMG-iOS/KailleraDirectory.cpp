#include "KailleraDirectory.hpp"

#include <algorithm>
#include <charconv>
#include <cctype>
#include <set>

namespace
{
std::string_view trim(std::string_view s)
{
    while (!s.empty() && std::isspace(static_cast<unsigned char>(s.front()))) s.remove_prefix(1);
    while (!s.empty() && std::isspace(static_cast<unsigned char>(s.back()))) s.remove_suffix(1);
    return s;
}

std::string_view take(std::string_view& input, char delimiter)
{
    const auto end = input.find(delimiter);
    const auto part = input.substr(0, end);
    input = end == input.npos ? std::string_view{} : input.substr(end + 1);
    return trim(part);
}

bool privateAddress(std::string_view host)
{
    if (host.starts_with("10.") || host.starts_with("127.") || host.starts_with("192.168.")) return true;
    if (host.starts_with("172."))
    {
        host.remove_prefix(4);
        const auto end = host.find('.');
        unsigned int octet = 0;
        if (end != host.npos)
        {
            const auto result = std::from_chars(host.data(), host.data() + end, octet);
            if (result.ec == std::errc{} && result.ptr == host.data() + end && octet >= 16 && octet <= 31) return true;
        }
    }
    return false;
}
}

std::vector<KailleraServer> parseKailleraDirectory(std::string_view data)
{
    std::vector<KailleraServer> servers;
    std::set<std::string> seen;
    if (data.size() > 1024 * 1024) return servers;
    while (!data.empty() && servers.size() < 2048)
    {
        const auto name = take(data, '\n');
        if (data.empty()) break;
        auto line = take(data, '\n');
        const auto address = take(line, ';');
        const auto players = take(line, ';');
        take(line, ';');
        take(line, ';');
        const auto region = take(line, ';');
        const auto colon = address.rfind(':');
        if (name.empty() || name.size() > 256 || colon == address.npos) continue;
        const auto host = address.substr(0, colon);
        const auto portText = address.substr(colon + 1);
        if (host.empty() || host.size() > 253 || portText.empty() || privateAddress(host) ||
            !std::all_of(host.begin(), host.end(), [](unsigned char c) { return std::isalnum(c) || c == '.' || c == '-'; })) continue;
        unsigned int port = 0;
        const auto result = std::from_chars(portText.data(), portText.data() + portText.size(), port);
        if (result.ec != std::errc{} || result.ptr != portText.data() + portText.size() || port == 0 || port > 65535) continue;
        if (!seen.insert(std::string(address)).second) continue;
        servers.push_back({std::string(name), std::string(host), std::string(players.substr(0, 64)),
                           std::string(region.substr(0, 128)), port});
    }
    return servers;
}
