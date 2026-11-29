#!/bin/bash
# Prepare an Ubuntu 24.04 WSL distro for building LineageOS 21 (Android 14).
# Run as root:  wsl -d Ubuntu-24.04 -u root -- bash scripts/setup_build_env.sh <user>
set -euo pipefail
USER_NAME="${1:?usage: setup_build_env.sh <unix-user>}"
export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y \
  bc bison build-essential ccache curl flex g++-multilib gcc-multilib git git-lfs \
  gnupg gperf imagemagick lib32readline-dev lib32z1-dev libelf-dev liblz4-tool lz4 \
  libsdl1.2-dev libssl-dev libxml2 libxml2-utils lzop pngcrush rsync schedtool \
  squashfs-tools xsltproc zip unzip zlib1g-dev python3 python-is-python3 \
  device-tree-compiler android-sdk-libsparse-utils e2fsprogs openssh-client \
  gcc-aarch64-linux-gnu u-boot-tools python3-pyelftools python3-setuptools swig \
  libgnutls28-dev uuid-dev gdisk dosfstools mtools xz-utils

# Old AOSP prebuilt clang (RenderScript) links libncurses.so.5/libtinfo.so.5,
# which Ubuntu 24.04 no longer ships; the .so.6 ABI is compatible for its use.
for lib in libncurses libtinfo; do
  [ -e /usr/lib/x86_64-linux-gnu/$lib.so.5 ] || ln -s $lib.so.6 /usr/lib/x86_64-linux-gnu/$lib.so.5
done
ldconfig

# repo launcher from Google's official download location
HOME_DIR="$(getent passwd "$USER_NAME" | cut -d: -f6)"
install -d -o "$USER_NAME" -g "$USER_NAME" "$HOME_DIR/bin"
curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo -o "$HOME_DIR/bin/repo"
chown "$USER_NAME:$USER_NAME" "$HOME_DIR/bin/repo"
chmod 0755 "$HOME_DIR/bin/repo"

# ccache settings for the build user
su - "$USER_NAME" -c 'grep -q USE_CCACHE ~/.bashrc || cat >> ~/.bashrc <<"EOF"

# Android build
export PATH="$HOME/bin:$PATH"
# ccache is not used: AOSP 14's build sandbox makes its cache dir read-only.
EOF
ccache -M 50G >/dev/null'

echo "== done =="
