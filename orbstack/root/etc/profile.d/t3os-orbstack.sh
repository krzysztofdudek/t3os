# shellcheck shell=sh
# OrbStack points the shells that it starts at the Mac's GPU, for windows on the Mac. The
# screens of agents have no GPU, and with these settings OpenGL and Vulkan fail on them.
if [ ! -e /dev/dri ]; then
  unset MESA_LOADER_DRIVER_OVERRIDE VK_LOADER_DRIVERS_DISABLE GSK_RENDERER ANGLE_DEFAULT_PLATFORM \
    LIBVA_DRIVER_NAME LIBVA_DRIVERS_PATH
fi
