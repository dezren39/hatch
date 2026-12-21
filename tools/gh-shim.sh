#!/bin/bash
# gh shim — restored 2026-11-30 by lane 0212-L (xaltha): the file was found
# missing (both ~/tools/bin/gh and /usr/local/bin/gh are symlinks to it),
# breaking every lane's pooled-gh route. Documented wiring (MEMORY.md):
# all gh work goes through pooled `fleet gh` (user token + 3 GitHub Apps
# via the cache daemon). FLEET_GH_RAW=1 is the no-rotation escape hatch.
if [ "${FLEET_GH_RAW:-}" = "1" ]; then
  exec /usr/bin/gh "$@"
fi
# Pin FLEET_GH_BIN to the pristine gh (restored 2026-11-30, pooled-gh
# recovery lane): without this pin, fleet gh resolves `gh` via PATH,
# lands back on this shim, and recurses into itself forever — the call
# never answers and each layer burns a cache-daemon token fetch. The
# documented original wiring always carried this pin; the 0212-L
# restoration dropped it.
export FLEET_GH_BIN="${FLEET_GH_BIN:-/usr/bin/gh}"
exec /home/hatch/tools/fleet gh "$@"
