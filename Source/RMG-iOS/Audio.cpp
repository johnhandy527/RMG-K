#define M64P_PLUGIN_PROTOTYPES
#include "m64p_common.h"
#include "m64p_plugin.h"
#include <SDL3/SDL.h>

#include <algorithm>
#include <array>
#include <cstdio>

namespace
{
AUDIO_INFO audio;
SDL_AudioStream* stream = nullptr;
SDL_AudioSpec format{SDL_AUDIO_S16, 2, 32000};
int volume = 100;
bool muted = false;

void updateVolume()
{
    if (stream)
        SDL_SetAudioStreamGain(stream, muted ? 0.f : volume / 100.f);
}
}

m64p_error CALL PluginStartup(m64p_dynlib_handle, void*, void (*)(void*, int, const char*))
{
    return M64ERR_SUCCESS;
}

m64p_error CALL PluginShutdown()
{
    RomClosed();
    return M64ERR_SUCCESS;
}

m64p_error CALL PluginGetVersion(m64p_plugin_type* type, int* version, int* api, const char** name, int* caps)
{
    if (type) *type = M64PLUGIN_AUDIO;
    if (version) *version = 0x010000;
    if (api) *api = 0x020000;
    if (name) *name = "RMG-K iOS Audio";
    if (caps) *caps = 0;
    return M64ERR_SUCCESS;
}

int CALL InitiateAudio(AUDIO_INFO info)
{
    audio = info;
    return 1;
}

int CALL RomOpen()
{
    format.freq = 32000;
    stream = SDL_OpenAudioDeviceStream(SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, &format, nullptr, nullptr);
    if (stream)
    {
        updateVolume();
        SDL_ResumeAudioStreamDevice(stream);
    }
    return 1; // Allow play even if the system has no active audio route.
}

void CALL RomClosed()
{
    SDL_DestroyAudioStream(stream);
    stream = nullptr;
}

void CALL AiDacrateChanged(int type)
{
    const unsigned clock = type == SYSTEM_PAL ? 49656530 : type == SYSTEM_MPAL ? 48628316 : 48681812;
    format.freq = clock / ((*audio.AI_DACRATE_REG & 0x3fff) + 1);
    if (stream)
        SDL_SetAudioStreamFormat(stream, &format, nullptr);
}

void CALL AiLenChanged()
{
    if (!stream || SDL_GetAudioStreamQueued(stream) > format.freq * 4 / 5)
        return;

    const unsigned address = *audio.AI_DRAM_ADDR_REG & 0x007ffffc;
    const unsigned bytes = std::min(*audio.AI_LEN_REG & 0x3fffcu, 0x800000u - address);
    const unsigned char* input = audio.RDRAM + address;
    // N64 words are stored in native order; swap the two 16-bit channels.
    std::array<unsigned char, 2048> buffer;
    for (unsigned offset = 0; offset < bytes;)
    {
        const unsigned count = std::min<unsigned>(buffer.size(), bytes - offset);
        for (unsigned i = 0; i < count; ++i)
            buffer[i] = input[offset + (i ^ 2)];
        if (!SDL_PutAudioStreamData(stream, buffer.data(), count))
            break;
        offset += count;
    }
}

void CALL ProcessAList() {}
void CALL SetSpeedFactor(int percent)
{
    if (stream && percent > 0)
        SDL_SetAudioStreamFrequencyRatio(stream, percent / 100.f);
}
void CALL VolumeSetLevel(int level) { volume = std::clamp(level, 0, 100); updateVolume(); }
void CALL VolumeUp() { VolumeSetLevel(volume + 5); }
void CALL VolumeDown() { VolumeSetLevel(volume - 5); }
int CALL VolumeGetLevel() { return muted ? 0 : volume; }
void CALL VolumeMute() { muted = !muted; updateVolume(); }
const char* CALL VolumeGetString()
{
    static char label[8];
    std::snprintf(label, sizeof(label), "%d%%", VolumeGetLevel());
    return label;
}
