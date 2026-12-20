#include "../Source/RMG-iOS/LobbyManifest.hpp"
#include <RMG-Core/Cheats.hpp>
#include <RMG-Core/NetplaySave.hpp>
#include <cassert>
#include <string>
#include <vector>
#include <zlib.h>

static void append32(std::string& s, unsigned n) { for (int i=0;i<4;++i) s.push_back(char(n>>(8*i))); }
int main()
{
    std::string cheats;
    assert(CoreSerializeNetplayCheats(std::vector<CoreCheat>{}, cheats));
    std::string manifest = "RMGKPMAN";
    append32(manifest, 1); append32(manifest, 1); append32(manifest, cheats.size()); manifest += cheats;
    assert(lobbyApplyManifest(manifest, ""));
    assert(CoreGetNetplaySaveData().IsEmpty());
    CoreNetplaySaveData expected;
    expected.Kinds[0] = {1, 2, 3, 4};
    std::string raw;
    assert(CoreSerializeNetplaySaveData(expected, raw));
    uLongf packedSize = compressBound(raw.size());
    std::string packed(packedSize, '\0');
    assert(compress2(reinterpret_cast<Bytef*>(packed.data()), &packedSize,
        reinterpret_cast<const Bytef*>(raw.data()), raw.size(), 9) == Z_OK);
    packed.resize(packedSize);
    std::string wrapped;
    for (int i=3;i>=0;--i) wrapped.push_back(char(raw.size() >> (8*i)));
    wrapped += packed;
    std::string withSave = "RMGKPMAN";
    append32(withSave, 1); append32(withSave, 3); append32(withSave, cheats.size());
    withSave += cheats; append32(withSave, wrapped.size()); withSave += wrapped;
    assert(lobbyApplyManifest(withSave, ""));
    assert(CoreGetNetplaySaveData() == expected);
    withSave[withSave.size() - wrapped.size()] = char(0x7f); // oversized advertised save
    assert(!lobbyApplyManifest(withSave, ""));
    assert(CoreGetNetplaySaveData() == expected);
    assert(!lobbyApplyManifest(manifest.substr(0, manifest.size()-1), ""));
    manifest[0] = 'X';
    assert(!lobbyApplyManifest(manifest, ""));
}
