#ifdef NDEBUG
#undef NDEBUG
#endif
#include <cassert>
#include <cstdlib>
#include <iostream>

#include "window_placement_math.h"

int main() {
  // Work area is physical-pixel rcWork; negative coordinates cover a monitor
  // left of the primary display, while the second case covers >100% DPI size.
  const auto left_monitor = CenterRectInWorkArea(
      {-1920, 0, 0, 1040}, {0, 0, 1180, 800});
  assert(left_monitor.left == -1550 && left_monitor.top == 120);
  assert((left_monitor.left + left_monitor.right) == -1920);
  assert((left_monitor.top + left_monitor.bottom) == 1040);
  std::cout << "work=(-1920,0)-(0,1040) window=(-1550,120)-(-370,920) "
               "center_delta_half_px=(0,0)\n";

  const auto high_dpi_monitor = CenterRectInWorkArea(
      {1920, 0, 3840, 1560}, {0, 0, 1770, 1200});
  // Work width 1920, window width 1770 -> (1920-1770)/2 = 75, so left is
  // 1920+75 = 1995 (a 2495/4265 pair would overflow the 5760 right edge).
  assert(high_dpi_monitor.left == 1995 && high_dpi_monitor.top == 180);
  assert((high_dpi_monitor.left + high_dpi_monitor.right) == 5760);
  assert((high_dpi_monitor.top + high_dpi_monitor.bottom) == 1560);
  std::cout << "work=(1920,0)-(3840,1560) window=(1995,180)-(3765,1380) "
               "center_delta_half_px=(0,0)\n";

  const auto parity_rounding = CenterRectInWorkArea(
      {0, 0, 1920, 1080}, {0, 0, 1181, 801});
  assert(parity_rounding.left == 369 && parity_rounding.top == 139);
  assert(std::abs((parity_rounding.left + parity_rounding.right) - 1920) <= 1);
  assert(std::abs((parity_rounding.top + parity_rounding.bottom) - 1080) <= 1);
  std::cout << "work=(0,0)-(1920,1080) window=(369,139)-(1550,940) "
               "center_delta_half_px=(-1,-1)\n";
}
