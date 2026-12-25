#!/usr/bin/env bash
# Ubuntu-shaped rootfs fixture: the layout a debootstrap'd Ubuntu tree has
# before systemd is installed. Used by the systemd detection/install tests.
#   /etc/os-release          ID=ubuntu, VERSION_CODENAME=noble
#   /usr/bin/apt-get         present (executable)
#   /sbin/init               absent (Ubuntu links it only after systemd)
#   no /lib/systemd/systemd  (minimal bootstrap has no init)
set -euo pipefail
t=$1
rm -rf "$t"
mkdir -p "$t/etc" "$t/usr/bin" "$t/usr/sbin" "$t/var/lib/dpkg" "$t/var/lib/apt/lists" "$t/bin" "$t/sbin" "$t/lib" "$t/usr/lib"
cat > "$t/etc/os-release" <<'EOF'
PRETTY_NAME="Ubuntu 24.04.2 LTS"
NAME="Ubuntu"
VERSION_ID="24.04"
VERSION="24.04.2 LTS (Noble Numbat)"
VERSION_CODENAME=noble
ID=ubuntu
ID_LIKE=debian
EOF
printf 'Ubuntu 24.04.2 LTS \\n \\l\n' > "$t/etc/issue"
for b in apt-get apt-cache dpkg; do : > "$t/usr/bin/$b"; chmod 755 "$t/usr/bin/$b"; done
: > "$t/var/lib/dpkg/status"
