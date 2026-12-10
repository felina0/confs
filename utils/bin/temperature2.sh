#!/bin/bash
# Temperatures, fans and power for whatever hardware this happens to be.
#
# Reads /sys/class/hwmon and /sys/class/power_supply directly: no lm-sensors,
# no hardcoded hwmon indices (they move across boots), no ThinkPad-only paths.
# Sections for absent hardware are skipped silently.
#
#   -a, --all   also show DIMM and ACPI zone temps, and sensor limits

set -u

UNIT=F  # F for normal, C for Celsius

ALL=0
case "${1:-}" in
    -a|--all) ALL=1 ;;
    -h|--help) sed -n '2,9p' "$0" | cut -c3-; exit 0 ;;
    '') ;;
    *) echo "$0: unknown option $1" >&2; exit 2 ;;
esac

W=12  # label column width

# --- helpers ---------------------------------------------------------------

# Strip unit suffixes and any other cruft: "20000mV" -> 20000
num() { local v=${1//[^0-9]/}; printf '%s' "${v:-0}"; }

say() { printf "%-${W}s%s\n" "$1" "$2"; }
cont() { printf "%-${W}s%s\n" "" "$1"; }

# Read a sysfs file, empty string if unreadable. Never writes to stderr.
get() { [ -r "$1" ] && cat "$1" 2>/dev/null || true; }

# millidegrees C -> "49.6C" / "121.3F"
fmt_temp() {
    local m=$1 t
    if [ "$UNIT" = F ]; then t=$(( (m * 9 / 5 + 50) / 100 + 320 )); else t=$(( (m + 50) / 100 )); fi
    printf '%s.%s%s' "$(( t / 10 ))" "$(( t % 10 ))" "$UNIT"
}

# microwatts -> "20.7W"
fmt_watts() {
    local t=$(( ($1 + 50000) / 100000 ))
    printf '%s.%sW' "$(( t / 10 ))" "$(( t % 10 ))"
}

# millivolts -> "20.0V", milliamps -> "4.5A"
fmt_milli() {
    local t=$(( ($1 + 50) / 100 ))
    printf '%s.%s%s' "$(( t / 10 ))" "$(( t % 10 ))" "$2"
}

# Every hwmon dir whose name matches $1 (a glob, so "iwlwifi*" works).
hwmon_by_name() {
    local d n
    for d in /sys/class/hwmon/hwmon*; do
        n=$(get "$d/name")
        case "$n" in $1) echo "$d" ;; esac
    done
}

# PCI address of a hwmon's device, e.g. "0000:03:00.0" -> "03:00.0"
hwmon_pci() {
    local p=$(readlink -f "$1/device" 2>/dev/null)
    case "${p##*/}" in
        *:*:*.*) p=${p##*/}; printf '%s' "${p#0000:}" ;;
    esac
}

# "ambient_f75303@4d" -> "ambient", "cpu@4c" -> "cpu", "Tctl" -> "Tctl"
strip_label() { local l=${1%%@*}; printf '%s' "${l%_f75303}"; }

# All temp*_input in a dir as "label value" pairs on one line.
# With --all, append the lowest real limit; -273150 is an invalid sentinel.
temps() {
    local d=$1 f base label val lim out= n=0
    for f in "$d"/temp*_input; do [ -r "$f" ] && n=$(( n + 1 )); done
    for f in "$d"/temp*_input; do
        val=$(get "$f"); [ -n "$val" ] || continue
        base=${f%_input}
        label=$(get "${base}_label")
        # Unlabelled single-sensor nodes read better with no label at all.
        [ -n "$label" ] || { [ "$n" = 1 ] || label=$(basename "$base"); }
        out="$out  ${label:+$(strip_label "$label") }$(fmt_temp "$val")"
        if [ "$ALL" = 1 ]; then
            # -273150 is "no limit set", and crit and max carry it independently.
            lim=$(get "${base}_crit")
            if [ -z "$lim" ] || [ "$lim" -le -273150 ] 2>/dev/null; then
                lim=$(get "${base}_max")
            fi
            if [ -n "$lim" ] && [ "$lim" -gt -273150 ] 2>/dev/null; then
                out="$out/max $(fmt_temp "$lim")"
            fi
        fi
    done
    printf '%s' "${out#  }"
}

# Is anything supplying us power right now?
on_external_power() {
    local d t
    for d in /sys/class/power_supply/*/; do
        t=$(get "$d/type")
        case "$t" in Mains|USB|USB_PD|USB_PD_DRP) ;; *) continue ;; esac
        [ "$(get "$d/online")" = 1 ] && return 0
    done
    return 1
}

# --- profile ---------------------------------------------------------------

prof=/sys/firmware/acpi/platform_profile
[ -r "$prof" ] || prof=/sys/class/platform-profile/platform-profile-0/profile
choices=${prof%/*}/platform_profile_choices
[ -r "$choices" ] || choices=${prof%/*}/choices

cur=$(get "$prof")
if [ -n "$cur" ]; then
    marked= ; suggest=
    for c in $(get "$choices"); do
        if [ "$c" = "$cur" ]; then
            marked="$marked *$c*"
        else
            marked="$marked $c"
            # Prefer balanced as the suggestion, else the first other choice.
            { [ -z "$suggest" ] || [ "$c" = balanced ]; } && suggest=$c
        fi
    done
    say "Profile:" "$cur ($(echo "$marked" | sed 's/^ //'))"
    [ -n "$suggest" ] && cont "Change with: echo $suggest | sudo tee $prof"
    echo
fi

# --- power in --------------------------------------------------------------

# USB-C sources, by their advertised PD capabilities. The best fixed PDO is
# the real ceiling; a UCSI node's current_max can overstate it.
for partner in /sys/class/typec/port*-partner; do
    pd=$(readlink -f "$partner/usb_power_delivery" 2>/dev/null) || continue
    [ -d "$pd/source-capabilities" ] || continue

    port=${partner##*/}; port=${port%-partner}
    best=0 bmv=0 bma=0
    for pdo in "$pd"/source-capabilities/*/; do
        mv=$(num "$(get "$pdo/voltage")")
        ma=$(num "$(get "$pdo/maximum_current")")
        [ "$mv" -gt 0 ] && [ "$ma" -gt 0 ] || continue
        w=$(( mv * ma / 1000000 ))
        [ "$w" -gt "$best" ] && { best=$w; bmv=$mv; bma=$ma; }
    done
    [ "$best" -gt 0 ] || continue

    # Matching UCSI psy: typec portN <-> ucsi-source-psy-USBC000:00(N+1)
    n=${port#port}
    psy=$(printf '/sys/class/power_supply/ucsi-source-psy-USBC000:%03d' $(( n + 1 )))
    neg=
    if [ "$(get "$psy/online")" = 1 ]; then
        nv=$(get "$psy/voltage_now")
        [ -n "$nv" ] && neg="; negotiated $(fmt_milli $(( nv / 1000 )) V)"
    else
        neg="; not drawing"
    fi
    say "Power:" "${best}W max @ $port  ($(fmt_milli "$bmv" V) x $(fmt_milli "$bma" A) PDO$neg)"
done

# Plain mains/barrel adapters (ThinkPads, iMac) have no PDO table.
for d in /sys/class/power_supply/*/; do
    [ "$(get "$d/type")" = Mains ] || continue
    name=$(basename "$d")
    [ "$(get "$d/online")" = 1 ] && say "Adapter:" "$name online" || say "Adapter:" "$name offline"
done

# --- battery ---------------------------------------------------------------

for d in /sys/class/power_supply/*/; do
    [ "$(get "$d/type")" = Battery ] || continue
    [ "$(get "$d/present")" = 0 ] && continue
    name=$(basename "$d")

    cap=$(get "$d/capacity")
    status=$(get "$d/status")

    # Watts: charge_* batteries report current+voltage, energy_* ones power_now.
    watts=
    cur_ua=$(get "$d/current_now"); vol_uv=$(get "$d/voltage_now")
    pow_uw=$(get "$d/power_now")
    if [ -n "$pow_uw" ] && [ "$pow_uw" -gt 0 ] 2>/dev/null; then
        watts=$(fmt_watts "$pow_uw")
    elif [ -n "$cur_ua" ] && [ -n "$vol_uv" ]; then
        # mA x mV == microwatts
        watts=$(fmt_watts $(( (cur_ua / 1000) * (vol_uv / 1000) )))
    fi
    case "$status" in
        Charging) watts="+$watts" ;;
        Discharging) watts="-$watts" ;;
    esac

    # Health against design capacity, charge_* or energy_* flavour.
    full=$(get "$d/charge_full"); design=$(get "$d/charge_full_design")
    [ -n "$full" ] || { full=$(get "$d/energy_full"); design=$(get "$d/energy_full_design"); }
    health=
    if [ -n "$full" ] && [ -n "$design" ] && [ "${design:-0}" -gt 0 ] 2>/dev/null; then
        h=$(( full * 1000 / design ))
        health="health $(( h / 10 )).$(( h % 10 ))%"
    fi
    cycles=$(get "$d/cycle_count")
    [ -n "$cycles" ] && [ "$cycles" != 0 ] && health="${health:+$health, }$cycles cycles"

    say "Battery:" "${cap:+$cap% }$status${watts:+  $watts}${health:+   ($health)}"

    # The Framework 16 symptom: plugged in but the adapter cannot meet load.
    if [ "$status" = Discharging ] && on_external_power; then
        cont "! on external power but discharging - adapter cannot meet load"
    fi
    printed=1
done
[ -n "${printed:-}" ] && echo

# --- fans ------------------------------------------------------------------
# Cascade: EC (Framework/Chromebook) -> thinkpad_acpi -> any hwmon with fans.

fan_line() {
    local d=$1 f val tgt out= fault=
    for f in "$d"/fan*_input; do
        val=$(get "$f"); [ -n "$val" ] || continue
        out="${out:+$out / }$val"
        [ "$(get "${f%_input}_fault")" = 1 ] && fault=" FAULT"
    done
    [ -n "$out" ] || return 1
    tgt=$(get "$d/fan1_target")
    printf '%s RPM%s%s' "$out" "${tgt:+   (target $tgt)}" "$fault"
}

fans=
for d in $(hwmon_by_name cros_ec); do
    fans=$(fan_line "$d") && { say "Fans:" "$fans   [cros_ec]"; break; }
done
if [ -z "$fans" ] && [ -r /proc/acpi/ibm/fan ]; then
    fans=$(awk '/^speed:/{print $2}' /proc/acpi/ibm/fan 2>/dev/null)
    [ -n "$fans" ] && say "Fans:" "$fans RPM   [thinkpad_acpi]"
fi
if [ -z "$fans" ]; then
    first= firstname=
    for d in /sys/class/hwmon/hwmon*; do
        line=$(fan_line "$d") || continue
        [ -n "$first" ] || { first=$line; firstname=$(get "$d/name"); }
        # A spinning fan beats a node that just happens to expose fan1_input=0.
        case "$line" in 0\ RPM*|"0 / 0 RPM"*) continue ;; esac
        fans=$line; say "Fans:" "$fans   [$(get "$d/name")]"; break
    done
    if [ -z "$fans" ] && [ -n "$first" ]; then
        fans=$first; say "Fans:" "$fans   [$firstname]"
    fi
fi

# --- cpu -------------------------------------------------------------------
# Label-driven, so AMD's Tctl and Intel's "Core N" both just work.

for d in $(hwmon_by_name 'k10temp') $(hwmon_by_name 'coretemp') $(hwmon_by_name 'zenpower'); do
    t=$(temps "$d"); [ -n "$t" ] && say "CPU:" "$t   [$(get "$d/name")]"
done

# --- gpu -------------------------------------------------------------------
# Two amdgpu nodes share the name; split them by PCI address. A power cap is
# a good tell for a discrete part.

for d in $(hwmon_by_name 'amdgpu') $(hwmon_by_name 'i915') $(hwmon_by_name 'xe') $(hwmon_by_name 'nouveau'); do
    t=$(temps "$d"); [ -n "$t" ] || continue
    pci=$(hwmon_pci "$d")
    cap=$(get "$d/power1_cap")
    pow=$(get "$d/power1_input"); [ -n "$pow" ] || pow=$(get "$d/power1_average")
    use=
    [ -n "$pow" ] && use="   $(fmt_watts "$pow")"
    [ -n "$cap" ] && [ "$cap" -gt 0 ] 2>/dev/null && use="$use / $(fmt_watts "$cap")"
    kind=iGPU
    [ -n "$cap" ] && [ "${cap:-0}" -gt 0 ] 2>/dev/null && kind=dGPU
    say "GPU $kind:" "$t$use   [$(get "$d/name")${pci:+ $pci}]"
done

# --- storage ---------------------------------------------------------------

for d in $(hwmon_by_name 'nvme') $(hwmon_by_name 'drivetemp'); do
    t=$(temps "$d"); [ -n "$t" ] && say "Storage:" "$t   [$(get "$d/name")]"
done

# --- wifi ------------------------------------------------------------------
# Prefix globs: mt7921_phy0, iwlwifi_1, ath11k_hwmon, ...

for d in $(hwmon_by_name 'mt79*') $(hwmon_by_name 'iwlwifi*') $(hwmon_by_name 'ath1*'); do
    t=$(temps "$d"); [ -n "$t" ] && say "WiFi:" "$t   [$(get "$d/name")]"
done

# --- ec zones --------------------------------------------------------------

for d in $(hwmon_by_name cros_ec); do
    t=$(temps "$d"); [ -n "$t" ] && say "EC zones:" "$t"
done

# --- noisy extras ----------------------------------------------------------

if [ "$ALL" = 1 ]; then
    for d in $(hwmon_by_name 'spd5118') $(hwmon_by_name 'jc42'); do
        t=$(temps "$d"); [ -n "$t" ] && say "DIMM:" "$t   [$(get "$d/name")]"
    done
    for d in $(hwmon_by_name 'acpitz'); do
        t=$(temps "$d"); [ -n "$t" ] && say "ACPI:" "$t"
    done
fi
