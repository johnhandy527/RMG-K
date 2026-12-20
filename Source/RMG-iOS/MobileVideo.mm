#import <OpenGLES/EAGL.h>
#import <OpenGLES/EAGLDrawable.h>
#import <OpenGLES/ES3/gl.h>
#import <QuartzCore/CAEAGLLayer.h>
#import <Foundation/Foundation.h>

#include "MobileVideo.hpp"
#include <RMG-Core/VidExt.hpp>

#include <atomic>
#include <dlfcn.h>

namespace
{
CAEAGLLayer* drawable;
EAGLContext* context;
std::atomic<bool> active{true};
GLuint framebuffer;
GLuint colorbuffer;
GLuint depthbuffer;
int pixelWidth;
int pixelHeight;

m64p_error closeVideo()
{
    if (context)
    {
        glDeleteFramebuffers(1, &framebuffer);
        glDeleteRenderbuffers(1, &colorbuffer);
        glDeleteRenderbuffers(1, &depthbuffer);
        [EAGLContext setCurrentContext:nil];
        context = nil;
        framebuffer = colorbuffer = depthbuffer = 0;
    }
    return M64ERR_SUCCESS;
}

m64p_error openVideo(int, int, int, int, int)
{
    if (!active)
        return M64ERR_INVALID_STATE;
    if (context)
        return M64ERR_SUCCESS;

    context = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3];
    if (!context || ![EAGLContext setCurrentContext:context])
    {
        context = nil;
        return M64ERR_SYSTEM_FAIL;
    }

    glGenFramebuffers(1, &framebuffer);
    glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
    glGenRenderbuffers(1, &colorbuffer);
    glBindRenderbuffer(GL_RENDERBUFFER, colorbuffer);
    if (![context renderbufferStorage:GL_RENDERBUFFER fromDrawable:drawable])
    {
        closeVideo();
        return M64ERR_SYSTEM_FAIL;
    }
    glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH, &pixelWidth);
    glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT, &pixelHeight);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, colorbuffer);

    glGenRenderbuffers(1, &depthbuffer);
    glBindRenderbuffer(GL_RENDERBUFFER, depthbuffer);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH_COMPONENT24, pixelWidth, pixelHeight);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, depthbuffer);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE)
    {
        closeVideo();
        return M64ERR_SYSTEM_FAIL;
    }
    return M64ERR_SUCCESS;
}
}

bool MobileVideoInit(CAEAGLLayer* layer, int width, int height)
{
    drawable = layer;
    pixelWidth = width;
    pixelHeight = height;
    m64p_video_extension_functions functions{};
    functions.Functions = 17;
    functions.VidExtFuncInit = [] { return M64ERR_SUCCESS; };
    functions.VidExtFuncQuit = closeVideo;
    functions.VidExtFuncListModes = [](m64p_2d_size* modes, int* count) {
        if (*count > 0)
            modes[0] = {static_cast<unsigned>(pixelWidth), static_cast<unsigned>(pixelHeight)};
        *count = *count > 0 ? 1 : 0;
        return M64ERR_SUCCESS;
    };
    functions.VidExtFuncListRates = [](m64p_2d_size, int* rates, int* count) {
        if (*count > 0)
            rates[0] = 60;
        *count = *count > 0 ? 1 : 0;
        return M64ERR_SUCCESS;
    };
    functions.VidExtFuncSetMode = openVideo;
    functions.VidExtFuncSetModeWithRate = [](int width, int height, int, int bpp, int mode, int flags) {
        return openVideo(width, height, bpp, mode, flags);
    };
    functions.VidExtFuncGLGetProc = [](const char* name) -> m64p_function {
        return reinterpret_cast<m64p_function>(dlsym(RTLD_DEFAULT, name));
    };
    functions.VidExtFuncGLSetAttr = [](m64p_GLattr, int) { return M64ERR_SUCCESS; };
    functions.VidExtFuncGLGetAttr = [](m64p_GLattr attr, int* value) {
        switch (attr)
        {
        case M64P_GL_CONTEXT_MAJOR_VERSION: *value = 3; break;
        case M64P_GL_CONTEXT_MINOR_VERSION: *value = 0; break;
        case M64P_GL_CONTEXT_PROFILE_MASK: *value = M64P_GL_CONTEXT_PROFILE_ES; break;
        case M64P_GL_DEPTH_SIZE: *value = 24; break;
        case M64P_GL_RED_SIZE:
        case M64P_GL_GREEN_SIZE:
        case M64P_GL_BLUE_SIZE:
        case M64P_GL_ALPHA_SIZE: *value = 8; break;
        default: *value = 0; break;
        }
        return M64ERR_SUCCESS;
    };
    functions.VidExtFuncGLSwapBuf = [] {
        if (!active)
            return M64ERR_INVALID_STATE;
        glBindRenderbuffer(GL_RENDERBUFFER, colorbuffer);
        return [context presentRenderbuffer:GL_RENDERBUFFER] ? M64ERR_SUCCESS : M64ERR_SYSTEM_FAIL;
    };
    functions.VidExtFuncSetCaption = [](const char*) { return M64ERR_SUCCESS; };
    functions.VidExtFuncToggleFS = [] { return M64ERR_UNSUPPORTED; };
    functions.VidExtFuncResizeWindow = [](int, int) { return M64ERR_UNSUPPORTED; };
    functions.VidExtFuncGLGetDefaultFramebuffer = [] { return framebuffer; };
    functions.VidExtFuncInitWithRenderMode = [](m64p_render_mode mode) {
        return mode == M64P_RENDER_OPENGL ? M64ERR_SUCCESS : M64ERR_UNSUPPORTED;
    };
    functions.VidExtFuncVKGetSurface = [](void**, void*) { return M64ERR_UNSUPPORTED; };
    functions.VidExtFuncVKGetInstanceExtensions = [](const char**[], uint32_t*) { return M64ERR_UNSUPPORTED; };
    return CoreSetupVidExt(functions);
}

void MobileVideoSetActive(bool isActive)
{
    active = isActive;
}
