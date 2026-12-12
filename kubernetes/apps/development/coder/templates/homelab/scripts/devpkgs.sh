#!/bin/sh
# build-essential + clang. apt installs land on the ephemeral rootfs, so the
# .debs are cached on the PVC and reinstalled offline on every start. The cache
# is keyed on libc6/libgcc-s1/libstdc++6 (libc6-dev pins libc6 exactly), so it
# is refetched only when an image bump moves them. Best-effort throughout.
# Ported from code-server's `y-devpkgs` init container and postStart hook.
CACHE="${HOME}/.cache/devpkgs"
KEY=$(dpkg-query -W -f='${Package}=${Version} ' libc6 libgcc-s1 libstdc++6 | sha256sum | cut -c1-16)
if [ "$(cat "${CACHE}/.key" 2>/dev/null)" != "${KEY}" ]; then
  if sudo apt-get update -qq && sudo apt-get install -y -qq --download-only --no-install-recommends build-essential clang; then
    rm -rf "${CACHE}.new" && mkdir -p "${CACHE}.new"
    cp /var/cache/apt/archives/*.deb "${CACHE}.new/"
    echo "${KEY}" > "${CACHE}.new/.key"
    rm -rf "${CACHE}" && mv "${CACHE}.new" "${CACHE}"
  else
    echo "devpkgs download failed, keeping the previous cache"
  fi
fi
sudo dpkg -i --skip-same-version "${CACHE}"/*.deb >/dev/null 2>&1 || echo "devpkgs install failed"
exit 0
