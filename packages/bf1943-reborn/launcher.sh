#!/usr/bin/env bash
set -eu
umask 077
export PATH="@tools@:$PATH"
data="${XDG_DATA_HOME:-$HOME/.local/share}/bf1943-reborn/game"
export RECOMPLAUNCHER_DATA="${XDG_CONFIG_HOME:-$HOME/.config}/bf1943-reborn"
mkdir -p "$data" "$RECOMPLAUNCHER_DATA"
cd "$RECOMPLAUNCHER_DATA"
unset APPIMAGE APPDIR
if [[ -n ${DISPLAY:-} && -z ${SDL_VIDEO_DRIVER:-} ]]; then
  export SDL_VIDEO_DRIVER=x11
fi
export LD_LIBRARY_PATH="@root@:@libs@:/run/opengl-driver/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "@root@/bf1943" "--game_data_root=$data" "$@"
