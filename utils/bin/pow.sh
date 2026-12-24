#!/bin/bash
set -x
awk '{printf("%.1fW ", $1 / 1e6)}' /sys/class/power_supply/BAT*/power_now
