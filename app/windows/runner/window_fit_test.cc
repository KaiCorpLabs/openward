// window_fit.h, without Windows. Not part of the app: the CI builds and runs
// it on Linux (.github/workflows/ci.yml).

#include "window_fit.h"

#include <cstdio>

using window_fit::Center;
using window_fit::Frame;
using window_fit::Plausible;

static int failures = 0;

// At 100 %.
static Frame Fit(const Frame& wanted, const Frame& area) {
  return window_fit::Fit(wanted, area, 760, 480);
}

static void expect(const char* what, const Frame& got, const Frame& want) {
  if (got.left == want.left && got.top == want.top &&
      got.width == want.width && got.height == want.height) {
    return;
  }
  failures++;
  std::fprintf(stderr, "%s: (%d,%d) %dx%d, not (%d,%d) %dx%d\n", what,
               got.left, got.top, got.width, got.height, want.left, want.top,
               want.width, want.height);
}

static void expect(const char* what, bool good) {
  if (good) return;
  failures++;
  std::fprintf(stderr, "%s\n", what);
}

int main() {
  // 1920x1080 with the taskbar below, 48 logical pixels.
  expect("first time, 100 %", Center(1280, 720, {0, 0, 1920, 1032}),
         {320, 156, 1280, 720});
  expect("first time, 150 %", Center(1920, 1080, {0, 0, 1920, 1008}),
         {0, 0, 1920, 1008});
  expect("first time, 200 %", Center(2560, 1440, {0, 0, 1920, 984}),
         {0, 0, 1920, 984});

  const Frame above = {0, 48, 1920, 1032};
  expect("taskbar above, first time", Center(1280, 720, above),
         {320, 204, 1280, 720});
  expect("taskbar above, under it", Fit({100, 0, 1280, 720}, above),
         {100, 48, 1280, 720});
  const Frame beside = {62, 0, 1858, 1080};
  expect("taskbar on the left", Fit({10, 10, 1280, 720}, beside),
         {62, 10, 1280, 720});

  // A second monitor, left of the main one and a little higher.
  const Frame second = {-1920, -200, 1920, 1032};
  expect("negative coordinates, as it was",
         Fit({-1800, -100, 1280, 720}, second), {-1800, -100, 1280, 720});
  expect("negative coordinates, first time", Center(1280, 720, second),
         {-1600, -44, 1280, 720});

  // Its monitor is gone: Windows gives the nearest.
  const Frame main_area = {0, 0, 1920, 1032};
  expect("monitor gone, on the left",
         Fit({-1800, -100, 1280, 720}, main_area), {0, 0, 1280, 720});
  expect("monitor gone, on the right",
         Fit({2500, 900, 1280, 720}, main_area), {640, 312, 1280, 720});
  expect("where it was", Fit({200, 100, 1000, 700}, main_area),
         {200, 100, 1000, 700});
  expect("from a bigger screen", Fit({300, 200, 2400, 1300}, main_area),
         {0, 0, 1920, 1032});

  // Left at 100 %, and now there is only a laptop's screen at 200 %.
  const Frame dense = {0, 0, 2560, 1504};
  expect("a monitor with a bigger scale",
         window_fit::Fit({2700, 900, 1000, 700}, dense, 1520, 960),
         {1040, 544, 1520, 960});
  expect("a bigger scale, and big enough",
         window_fit::Fit({100, 50, 1600, 1000}, dense, 1520, 960),
         {100, 50, 1600, 1000});

  // Windows may still make it as big as the minimum: the title bar and its
  // corner stay in sight.
  const Frame small = {0, 40, 640, 400};
  expect("area under the minimum", Fit({50, 90, 760, 480}, small), small);
  expect("area under the minimum, first time", Center(1280, 720, small),
         small);

  expect("a stored frame", Plausible({-1800, -100, 1280, 720}));
  expect("no size", !Plausible({0, 0, 0, 0}));
  expect("a negative size", !Plausible({0, 0, -1280, 720}));
  expect("under the minimum", !Plausible({0, 0, 759, 480}));
  expect("too big", !Plausible({0, 0, 2147483647, 720}));
  expect("too far", !Plausible({0, -2147483647 - 1, 1280, 720}));

  if (failures == 0) std::puts("window_fit: ok");
  return failures == 0 ? 0 : 1;
}
