#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

// Bounded, in-order assembly for the desktop lobby's keyframe chunks.
class MobileSpectateKeyframe
{
public:
    enum class Result { Invalid, Pending, Complete };
    Result append(int frame, int index, int count, const void* data, std::size_t size,
                  std::vector<unsigned char>& decoded);
    void clear();
    bool pending() const { return next_ != 0; }

private:
    int frame_ = -1;
    int count_ = 0;
    int next_ = 0;
    std::vector<unsigned char> encoded_;
};
