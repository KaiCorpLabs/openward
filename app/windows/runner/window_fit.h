#ifndef RUNNER_WINDOW_FIT_H_
#define RUNNER_WINDOW_FIT_H_

#include <algorithm>

// Where a window goes on a screen. No Windows types, so that
// window_fit_test.cc runs anywhere.
namespace window_fit {

// Under this, in logical pixels, the window holds too little to work in. As
// on macOS.
constexpr int kMinWidth = 760;
constexpr int kMinHeight = 480;

// In screen pixels: a monitor left of the main one or above it has negative
// coordinates.
struct Frame {
  int left;
  int top;
  int width;
  int height;
};

// Whether a stored frame can be one that this app left. The limits also keep
// the sums below far from overflowing.
inline bool Plausible(const Frame& frame) {
  constexpr int kFar = 1 << 16;
  return frame.width >= kMinWidth && frame.width <= kFar &&
         frame.height >= kMinHeight && frame.height <= kFar &&
         frame.left >= -kFar && frame.left <= kFar && frame.top >= -kFar &&
         frame.top <= kFar;
}

// |wanted| inside |area|: smaller if it does not fit, and moved no more than
// it takes. Left on a monitor with a smaller scale it may be under
// |min_width| or |min_height|, which are what this one asks for.
inline Frame Fit(const Frame& wanted, const Frame& area, int min_width,
                 int min_height) {
  const int width = std::min(std::max(wanted.width, min_width), area.width);
  const int height =
      std::min(std::max(wanted.height, min_height), area.height);
  return {std::clamp(wanted.left, area.left, area.left + area.width - width),
          std::clamp(wanted.top, area.top, area.top + area.height - height),
          width, height};
}

// The first time: in the middle of |area|.
inline Frame Center(int width, int height, const Frame& area) {
  width = std::min(width, area.width);
  height = std::min(height, area.height);
  return {area.left + (area.width - width) / 2,
          area.top + (area.height - height) / 2, width, height};
}

}  // namespace window_fit

#endif  // RUNNER_WINDOW_FIT_H_
