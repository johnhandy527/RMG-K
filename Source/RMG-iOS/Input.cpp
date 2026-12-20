#define M64P_PLUGIN_PROTOTYPES
#include "m64p_common.h"
#include "m64p_plugin.h"
#include <SDL3/SDL.h>

#include <algorithm>
#include <cstdlib>

namespace
{
SDL_Gamepad* gamepad = nullptr;

int axis(SDL_GamepadAxis which)
{
    const int value = SDL_GetGamepadAxis(gamepad, which);
    return std::abs(value) < 4096 ? 0 : std::clamp(value * 85 / 32767, -85, 85);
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
    if (type) *type = M64PLUGIN_INPUT;
    if (version) *version = 0x010000;
    if (api) *api = 0x020100;
    if (name) *name = "RMG-K iOS Gamepad";
    if (caps) *caps = 0;
    return M64ERR_SUCCESS;
}

void CALL InitiateControllers(CONTROL_INFO info)
{
    for (int i = 0; i < 4; ++i)
        info.Controls[i] = {i == 0, 0, PLUGIN_NONE, CONT_TYPE_STANDARD};
}

int CALL RomOpen()
{
    int count = 0;
    SDL_JoystickID* controllers = SDL_GetGamepads(&count);
    if (controllers && count > 0)
        gamepad = SDL_OpenGamepad(controllers[0]);
    SDL_free(controllers);
    return 1;
}

void CALL RomClosed()
{
    if (gamepad)
        SDL_CloseGamepad(gamepad);
    gamepad = nullptr;
}

void CALL GetKeys(int control, BUTTONS* keys)
{
    keys->Value = 0;
    if (control != 0 || !gamepad)
        return;

    const auto button = [](SDL_GamepadButton which) { return SDL_GetGamepadButton(gamepad, which); };
    keys->A_BUTTON = button(SDL_GAMEPAD_BUTTON_SOUTH);
    keys->B_BUTTON = button(SDL_GAMEPAD_BUTTON_WEST);
    keys->START_BUTTON = button(SDL_GAMEPAD_BUTTON_START);
    keys->L_TRIG = button(SDL_GAMEPAD_BUTTON_LEFT_SHOULDER);
    keys->R_TRIG = button(SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER);
    keys->Z_TRIG = SDL_GetGamepadAxis(gamepad, SDL_GAMEPAD_AXIS_LEFT_TRIGGER) > 8192 ||
                   SDL_GetGamepadAxis(gamepad, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER) > 8192;
    keys->U_DPAD = button(SDL_GAMEPAD_BUTTON_DPAD_UP);
    keys->D_DPAD = button(SDL_GAMEPAD_BUTTON_DPAD_DOWN);
    keys->L_DPAD = button(SDL_GAMEPAD_BUTTON_DPAD_LEFT);
    keys->R_DPAD = button(SDL_GAMEPAD_BUTTON_DPAD_RIGHT);
    keys->X_AXIS = axis(SDL_GAMEPAD_AXIS_LEFTX);
    keys->Y_AXIS = -axis(SDL_GAMEPAD_AXIS_LEFTY);
    keys->U_CBUTTON = SDL_GetGamepadAxis(gamepad, SDL_GAMEPAD_AXIS_RIGHTY) < -16384;
    keys->D_CBUTTON = SDL_GetGamepadAxis(gamepad, SDL_GAMEPAD_AXIS_RIGHTY) > 16384;
    keys->L_CBUTTON = SDL_GetGamepadAxis(gamepad, SDL_GAMEPAD_AXIS_RIGHTX) < -16384;
    keys->R_CBUTTON = SDL_GetGamepadAxis(gamepad, SDL_GAMEPAD_AXIS_RIGHTX) > 16384;
}

void CALL ControllerCommand(int, unsigned char*) {}
void CALL ReadController(int, unsigned char*) {}
void CALL SDL_KeyDown(int, int) {}
void CALL SDL_KeyUp(int, int) {}
