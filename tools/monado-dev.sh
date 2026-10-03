#!/usr/bin/env bash
set -euo pipefail
export QWERTY_ENABLE=1 QWERTY_COMBINE=1 XRT_DEBUG_GUI=1
export XRT_COMPOSITOR_FORCE_XCB=1 XRT_COMPOSITOR_XCB_FULLSCREEN=0
export XRT_COMPOSITOR_DEFAULT_FRAMERATE=120
exec "$HOME/monado/build/src/xrt/targets/service/monado-service"
