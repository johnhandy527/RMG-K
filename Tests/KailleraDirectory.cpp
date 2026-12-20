#include "../Source/RMG-iOS/KailleraDirectory.hpp"
#include <cassert>
#include <string>

int main()
{
    const auto entries = parseKailleraDirectory(
        "Example server\r\n203.0.113.9:27888;3/40;0;ESF;Europe\r\n"
        "Duplicate\n203.0.113.9:27888;0/40;0;ESF;Europe\n"
        "Private\n192.168.1.5:27888;0/10;0;ESF;Home\n"
        "Bad port\nexample.com:65536;0/10;0;ESF;\n"
        "Bad host\nexample.com/path:27888;0/10;0;ESF;\n"
        "Domain\nexample.com:1234;0/8;0;ESF;US");
    assert(entries.size() == 2);
    assert(entries[0].name == "Example server" && entries[0].host == "203.0.113.9");
    assert(entries[0].port == 27888 && entries[0].players == "3/40" && entries[0].region == "Europe");
    assert(entries[1].host == "example.com" && entries[1].port == 1234);
    assert(parseKailleraDirectory("Incomplete\n").empty());
    assert(parseKailleraDirectory(std::string(1024 * 1024 + 1, 'x')).empty());
}
