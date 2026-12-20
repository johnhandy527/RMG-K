#pragma once

#include <string>
#include <string_view>
#include <vector>

struct KailleraServer
{
    std::string name, host, players, region;
    unsigned int port;
};

std::vector<KailleraServer> parseKailleraDirectory(std::string_view data);
