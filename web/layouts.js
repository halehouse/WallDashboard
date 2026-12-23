/* Wall Dashboard layout presets. Grid: 48 columns x 28 rows inside the stage margins.
   Each widget has type, x, y, w, h in grid units. Keep this file strict JSON from the first opening brace:
   the Mac app reads it too. */
window.WALL_PRESETS = {
  "current": {
    "name": "Current",
    "widgets": [
      {"type": "clock",   "x": 0,  "y": 0,  "w": 24, "h": 13},
      {"type": "weather", "x": 24, "y": 0,  "w": 24, "h": 13},
      {"type": "events",  "x": 0,  "y": 13, "w": 34, "h": 15},
      {"type": "month",   "x": 34, "y": 13, "w": 14, "h": 15}
    ]
  },
  "calendar": {
    "name": "Calendar focus",
    "widgets": [
      {"type": "clock",   "x": 0,  "y": 0,  "w": 16, "h": 8},
      {"type": "weather", "x": 0,  "y": 8,  "w": 16, "h": 8},
      {"type": "month",   "x": 0,  "y": 16, "w": 16, "h": 12},
      {"type": "events",  "x": 16, "y": 0,  "w": 32, "h": 28}
    ]
  },
  "bigclock": {
    "name": "Big clock",
    "widgets": [
      {"type": "clock",   "x": 0,  "y": 0,  "w": 48, "h": 16},
      {"type": "weather", "x": 0,  "y": 16, "w": 22, "h": 12},
      {"type": "events",  "x": 22, "y": 16, "w": 26, "h": 12}
    ]
  }
};
