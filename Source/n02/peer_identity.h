#pragma once

#include <string>
#include <string_view>

// Peers exchange the build identity before enabling Apple-compatible P2P play.
namespace peer_identity
{
inline std::string message(std::string_view version)
{
    return "RMGK:APPLE:" + std::string(version);
}
inline bool matches(std::string_view received, std::string_view version)
{
    return received == message(version);
}
}
