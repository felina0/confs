#!/bin/bash
printf "platform_profile=%s\n" "$(cat /sys/firmware/acpi/platform_profile)"
_sensors="$(sensors)"
_sensors_fahrenheit="$(sensors --fahrenheit)"
for i in $(seq $(nproc)); do
    printf "rpm=%s cpu=%s %s\n" "$(awk '/speed/{print $2}' /proc/acpi/ibm/fan)" "$(echo -e "$_sensors" | awk '/Package/{print $4}')" "$(echo -e "$_sensors_fahrenheit" | awk '/Package/{print $4}')"
done
