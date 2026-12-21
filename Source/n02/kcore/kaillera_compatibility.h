#pragma once

#include <array>
#include <cstddef>
#include <string_view>

// Kaillera packet intervals as exposed by SupraClient. Zero is RMG-K's
// standard mode; it still logs in using the original LAN interval.
inline constexpr std::array<const char*, 7> kailleraConnectionPresets{
    "Standard (LAN)", "SupraClient: LAN", "SupraClient: Excellent", "SupraClient: Good",
    "SupraClient: Average", "SupraClient: Low", "SupraClient: Bad"
};

constexpr int kailleraNormalizePreset(int preset)
{
    return preset > 0 && static_cast<std::size_t>(preset) < kailleraConnectionPresets.size()
        ? preset : 0;
}

constexpr char kailleraConnectionType(int preset)
{
    const int selected = kailleraNormalizePreset(preset);
    return static_cast<char>(selected == 0 ? 1 : selected);
}

// The server reports the emulator, not the Kaillera client library. A
// different external label can merit a confirmation, never a compatibility
// guarantee. Keep RMG-K's own build and CPU-mode distinctions intact.
constexpr bool kailleraCanConfirmExternalRoom(int preset, std::string_view emulator)
{
    constexpr std::string_view prefix = "RMG-K ";
    constexpr std::string_view suffix = " [Interpreter]";
    return kailleraNormalizePreset(preset) != 0 && !emulator.empty() &&
        emulator != "RMG-K" && emulator.substr(0, prefix.size()) != prefix &&
        (emulator.size() < suffix.size() || emulator.substr(emulator.size() - suffix.size()) != suffix);
}
