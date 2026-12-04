#!/bin/bash
# UNIT=  # For Celsius
UNIT=--fahrenheit  # For normal

random_profile_option='cat /sys/firmware/acpi/platform_profile_choices | tr " " "\n" | grep -v "$(cat /sys/firmware/acpi/platform_profile)" | shuf | head -n1'

printf "Profile:%s\n%s\n" \
    "  # Change with: echo $(bash -c "$random_profile_option") | sudo tee /sys/firmware/acpi/platform_profile" \
    "$(cat /sys/firmware/acpi/platform_profile)"

printf "Fan RPM:\n%s\n" \
    "$(awk '/speed/{print $2}' /proc/acpi/ibm/fan)"

_sensors="$(sensors $UNIT)"

echo "$(nproc) CPUs:"
echo -e "$_sensors" | awk '/^Core/{print $3}' | sort -n
echo "Storage:"
echo -e "$_sensors" | grep -A1 "^Adapter: PCI adapter" | awk "/^Composite/{print \$2}"
echo "iwlwifi:"
echo -e "$_sensors" | grep -A2 "^iwlwifi" | awk "/^temp/{print \$2}"
