#!/bin/bash
# gh shim — restored 2026-11-30 by lane 0212-L (xaltha): the file was found
# missing (both ~/tools/bin/gh and /usr/local/bin/gh are symlinks to it),
# breaking every lane's pooled-gh route. Documented wiring (MEMORY.md):
# all gh work goes through pooled `fleet gh` (user token + 3 GitHub Apps
# via the cache daemon). FLEET_GH_RAW=1 is the no-rotation escape hatch.
if [ "${FLEET_GH_RAW:-}" = "1" ]; then
  exec /usr/bin/gh "$@"
fi
exec /home/hatch/tools/fleet gh "$@"
