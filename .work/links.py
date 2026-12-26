from pathlib import Path as P

# 1. Arch Linux ARM: https://archlinuxarm.org is the host with a valid cert.
p = P('src/features/105-archlinuxarm-download.sh'); s = p.read_text()
s = s.replace("SYSTUI_DL_ALARM_CANONICAL=\"https://os.archlinuxarm.org\"", "SYSTUI_DL_ALARM_CANONICAL=\"https://archlinuxarm.org\"")
s = s.replace("systui_archlinuxarm_rewrite_url \"$url\" 'https://os.archlinuxarm.org'", "systui_archlinuxarm_rewrite_url \"$url\" 'https://archlinuxarm.org'")
s = s.replace("# The full candidate list for an Arch Linux ARM URL: the official rootfs host\n# first (plain HTTP is what upstream publishes), then the HTTPS mirror that\n# presents a valid certificate for its own name.",
              "# The full candidate list for an Arch Linux ARM URL: the official HTTPS host\n# first, then the regional HTTPS mirror. Both verify cleanly; os.archlinuxarm.org\n# and mirror.archlinuxarm.org have a certificate hostname mismatch.")
s = s.replace('''        http://mirror.archlinuxarm.org/*|https://mirror.archlinuxarm.org/*)
            systui_archlinuxarm_rewrite_url "$url" 'https://archlinuxarm.org'
            systui_archlinuxarm_rewrite_url "$url" 'https://ca.us.mirror.archlinuxarm.org'
            ;;
''','''        http://mirror.archlinuxarm.org/*|https://mirror.archlinuxarm.org/*|\
        http://os.archlinuxarm.org/*|https://os.archlinuxarm.org/*)
            systui_archlinuxarm_rewrite_url "$url" 'https://archlinuxarm.org'
            systui_archlinuxarm_rewrite_url "$url" 'https://ca.us.mirror.archlinuxarm.org'
            ;;
''')
s = s.replace('''systui_archlinuxarm_rewrite_url() { # <url> <base>
    local url="$1" base="$2" path
    case "$url" in
        http://mirror.archlinuxarm.org/*|https://mirror.archlinuxarm.org/*)
            path=${url#*://mirror.archlinuxarm.org}
            printf '%s%s\\n' "$base" "$path"
            ;;
        *) printf '%s\\n' "$url" ;;
    esac
}''','''systui_archlinuxarm_rewrite_url() { # <url> <base>
    local url="$1" base="$2" path
    case "$url" in
        *://mirror.archlinuxarm.org/*|*://os.archlinuxarm.org/*)
            path=/${url#*archlinuxarm.org/}
            printf '%s%s\\n' "$base" "$path"
            ;;
        *) printf '%s\\n' "$url" ;;
    esac
}''')
p.write_text(s)

p = P('src/rootfs/downloads.sh'); s = p.read_text()
s = s.replace('SYSTUI_DL_ALARM_CANONICAL="https://os.archlinuxarm.org"', 'SYSTUI_DL_ALARM_CANONICAL="https://archlinuxarm.org"')
s = s.replace('''    case "$url" in
        http://mirror.archlinuxarm.org/*|https://mirror.archlinuxarm.org/*)
''','''    case "$url" in
        *://mirror.archlinuxarm.org/*|*://os.archlinuxarm.org/*)
''')
p.write_text(s)

# 2. Tests: the live-verified host is archlinuxarm.org
for name in ['test-archlinuxarm-download-final.sh', 'test-rootfs-downloads.sh']:
    p = P('tests/' + name); s = p.read_text()
    s = s.replace('https://os.archlinuxarm.org', 'https://archlinuxarm.org')
    p.write_text(s)

# 3. Tumbleweed: the '/ports/<arch>/' prefix is only for Leap; Tumbleweed has
#    its own aarch64/riscv64 trees and does not use /ports/.
p = P('src/features/003-rootfs.sh'); s = p.read_text()
a = '''    case "$suse_arch" in
        aarch64|armv7hl|riscv64)
            case "$repo" in
                */ports/*) ;;
                https://download.opensuse.org/*|http://download.opensuse.org/*)
                    repo="${repo/download.opensuse.org\\//download.opensuse.org/ports/$suse_arch/}" ;;
            esac ;;
    esac '''
assert s.count(a) == 1
s = s.replace(a, '''    if [ "$distro" != tumbleweed ]; then
        case "$suse_arch" in
            aarch64|armv7hl|riscv64)
                case "$repo" in
                    */ports/*) ;;
                    https://download.opensuse.org/*|http://download.opensuse.org/*)
                        repo="${repo/download.opensuse.org\\//download.opensuse.org/ports/$suse_arch/}" ;;
                esac ;;
        esac
    fi ''')
p.write_text(s)
print('ok')
