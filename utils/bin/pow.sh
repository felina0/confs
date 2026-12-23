#!/bin/bash
cat /sys/class/power_supply/BAT0/power_now | awk '{printf("%.1fW", $1 / 1e6)}'
