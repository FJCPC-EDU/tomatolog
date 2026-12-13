#ifndef RUNNER_WINDOW_PLACEMENT_MATH_H_
#define RUNNER_WINDOW_PLACEMENT_MATH_H_

// Rectangles passed here use one coordinate space: Win32 physical pixels.
struct WindowPlacementRect {
  long left;
  long top;
  long right;
  long bottom;
};

inline WindowPlacementRect CenterRectInWorkArea(
    const WindowPlacementRect& work_area,
    const WindowPlacementRect& window) {
  const long width = window.right - window.left;
  const long height = window.bottom - window.top;
  const long work_width = work_area.right - work_area.left;
  const long work_height = work_area.bottom - work_area.top;
  const long x = work_area.left + (work_width - width) / 2;
  const long y = work_area.top + (work_height - height) / 2;
  return {x, y, x + width, y + height};
}

#endif  // RUNNER_WINDOW_PLACEMENT_MATH_H_
