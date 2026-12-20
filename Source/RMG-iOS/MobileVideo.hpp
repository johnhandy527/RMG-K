#pragma once

@class CAEAGLLayer;

bool MobileVideoInit(CAEAGLLayer* layer, int width, int height);
void MobileVideoSetActive(bool active);
