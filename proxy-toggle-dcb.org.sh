#!/bin/bash
set -euo pipefail

WG_IP="${WG_IP:-172.18.1.3}"
PROXY_SERVER="${PROXY_SERVER:-172.18.1.2}"
PROXY_PORT="${PROXY_PORT:-8118}"
DRY_RUN="${DRY_RUN:-0}"

if [[ "$DRY_RUN" != "0" && "$DRY_RUN" != "1" ]]; then
    echo "DRY_RUN must be 0 or 1" >&2
    exit 2
fi

for command in awk ifconfig networksetup route; do
    if ! command -v "$command" >/dev/null 2>&1; then
        echo "Required command not found: $command" >&2
        exit 1
    fi
done

find_wireguard_interface() {
    local interfaces
    if ! interfaces=$(ifconfig -a); then
        echo "Unable to inspect network interfaces with ifconfig." >&2
        return 2
    fi

    printf '%s\n' "$interfaces" | awk -v wg_ip="$WG_IP" '
        /^[^[:space:]].*: flags=/ {
            interface = $1
            sub(/:$/, "", interface)
        }
        $1 == "inet" && $2 == wg_ip && interface ~ /^utun[0-9]+$/ {
            print interface
            exit
        }
    '
}

service_for_device() {
    networksetup -listnetworkserviceorder | awk -v device="$1" '
        /^\([^)]*\) / {
            service = substr($0, index($0, ") ") + 2)
            next
        }
        /Hardware Port:/ && index($0, "Device: " device ")") {
            print service
            exit
        }
    '
}

list_service_devices() {
    networksetup -listnetworkserviceorder | awk '
        /^\([^)]*\) / {
            service = substr($0, index($0, ") ") + 2)
            next
        }
        /Hardware Port:/ {
            if (match($0, /Device: [^)]*/)) {
                device = substr($0, RSTART + 8, RLENGTH - 8)
                if (device != "") {
                    print service "\t" device
                }
            }
        }
    '
}

list_network_services() {
    networksetup -listnetworkserviceorder | awk '
        /^\([^)]*\) / {
            service = substr($0, index($0, ") ") + 2)
            if (service != "") {
                print service
            }
        }
    '
}

device_is_active() {
    ifconfig "$1" 2>/dev/null | awk '
        /status: active/ { active = 1 }
        /^[[:space:]]*inet / { has_ipv4 = 1 }
        END { exit !(active && has_ipv4) }
    '
}

active_physical_services() {
    list_service_devices | while IFS=$'\t' read -r service device; do
        case "$device" in
            utun*|bridge*|lo*)
                continue
                ;;
        esac

        if device_is_active "$device"; then
            printf '%s\n' "$service"
        fi
    done | awk '!seen[$0]++'
}

services_for_proxy() {
    local default_device service

    default_device=$(route -n get default 2>/dev/null |
        awk '$1 == "interface:" { print $2; exit }' || true)

    case "$default_device" in
        ""|utun*|bridge*|lo*)
            ;;
        *)
            service=$(service_for_device "$default_device")
            if [[ -n "$service" ]] && device_is_active "$default_device"; then
                printf '%s\n' "$service"
                return
            fi
            ;;
    esac

    active_physical_services
}

networksetup_change() {
    if [[ "$DRY_RUN" == "1" ]]; then
        printf 'DRY RUN: networksetup'
        printf ' %q' "$@"
        printf '\n'
    else
        networksetup "$@"
    fi
}

proxy_matches() {
    local kind service settings

    kind="$1"
    service="$2"
    if ! settings=$(networksetup "-get${kind}proxy" "$service" 2>/dev/null); then
        echo "Unable to read $kind proxy settings for network service '$service'." >&2
        return 2
    fi

    printf '%s\n' "$settings" | awk \
        -v expected_server="$PROXY_SERVER" \
        -v expected_port="$PROXY_PORT" '
        $1 == "Server:" { server = $2 }
        $1 == "Port:" { port = $2 }
        END { exit !(server == expected_server && port == expected_port) }
    '
}

disable_managed_proxies() {
    local service found services status
    found=0
    if ! services=$(list_network_services); then
        echo "Unable to list macOS network services." >&2
        return 1
    fi

    while IFS= read -r service; do
        [[ -n "$service" ]] || continue

        if proxy_matches web "$service"; then
            networksetup_change -setwebproxystate "$service" off
            found=1
        else
            status=$?
            if [[ "$status" -ne 1 ]]; then
                return "$status"
            fi
        fi
        if proxy_matches secureweb "$service"; then
            networksetup_change -setsecurewebproxystate "$service" off
            found=1
        else
            status=$?
            if [[ "$status" -ne 1 ]]; then
                return "$status"
            fi
        fi
    done <<< "$services"

    if [[ "$DRY_RUN" == "1" ]]; then
        if [[ "$found" == "1" ]]; then
            echo "Dry run: would disable the DCB proxy on matching network services."
        else
            echo "Dry run: no matching DCB proxy settings found."
        fi
    elif [[ "$found" == "1" ]]; then
        echo "DCB proxy disabled on matching network services."
    else
        echo "No matching DCB proxy settings found; nothing to disable."
    fi
}

if ! wireguard_interface=$(find_wireguard_interface); then
    echo "Unable to determine WireGuard interface status; leaving proxy settings unchanged." >&2
    exit 1
fi

if [[ -n "$wireguard_interface" ]]; then
    services=$(services_for_proxy)
    if [[ -z "$services" ]]; then
        echo "WireGuard is active on $wireguard_interface, but no active network service was found." >&2
        exit 1
    fi

    while IFS= read -r service; do
        [[ -n "$service" ]] || continue
        networksetup_change -setwebproxy "$service" "$PROXY_SERVER" "$PROXY_PORT"
        networksetup_change -setsecurewebproxy "$service" "$PROXY_SERVER" "$PROXY_PORT"
        networksetup_change -setproxybypassdomains \
            "$service" "localhost" "127.0.0.1" "*.local"
    done <<< "$services"

    if [[ "$DRY_RUN" == "1" ]]; then
        echo "Dry run: would enable the DCB proxy for WireGuard interface $wireguard_interface."
    else
        echo "DCB proxy enabled for WireGuard interface $wireguard_interface."
    fi
else
    disable_managed_proxies
fi
