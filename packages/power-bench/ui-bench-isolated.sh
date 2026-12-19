# ui-bench-isolated [seconds] [Hz]: run ui-bench inside a headless cage
# compositor so it works while the desktop is locked or nobody is present.
# Renders on the boot-VGA GPU (the iGPU on hybrid laptops), never a dGPU,
# unless UI_RENDER_NODE=/dev/dri/renderDN is given. The panel is not involved,
# so frame pacing comes from wlroots' headless 60 Hz timer.
node=${UI_RENDER_NODE-}
if [[ -z $node ]]; then
  for dev in /sys/class/drm/renderD*; do
    if [[ $(cat "$dev/device/boot_vga" 2>/dev/null) == 1 ]]; then
      node=/dev/dri/${dev##*/}
      break
    fi
  done
fi
[[ -n $node ]] || { echo "ui-bench-isolated: no boot_vga render node; set UI_RENDER_NODE" >&2; exit 2; }

export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
unset WAYLAND_DISPLAY DISPLAY HYPRLAND_INSTANCE_SIGNATURE WAYLAND_SOCKET
export WLR_BACKENDS=headless WLR_RENDERER=gles2 WLR_HEADLESS_OUTPUTS=1 WLR_RENDER_DRM_DEVICE=$node

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
printf '%s\n' "$@" > "$work/args"
# cage runs exactly one client and exits with it. The inner script expands
# its own positional arguments.
# shellcheck disable=SC2016
cage -- bash -c 'mapfile -t a < "$1/args"; ui-bench "${a[@]}" > "$1/out"; echo $? > "$1/rc"' _ "$work" 2> "$work/log" || true
rc=$(cat "$work/rc" 2>/dev/null || echo 99)
cat "$work/out" 2>/dev/null || true
if [[ $rc != 0 ]]; then tail -20 "$work/log" >&2; fi
exit "$rc"
