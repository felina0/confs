# Mic setup (PipeWire 1.6 / WirePlumber 0.5, X1 Carbon Gen 11)

Applied 2026-12-10: steps 1, 2 and 4. Step 3 has not been applied.

DMIC = `alsa_input.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Mic1__source`

## Files to copy to another PC
- `~/.config/wireplumber/wireplumber.conf.d/50-bt-a2dp-only.conf`
- `~/.config/pipewire/pipewire.conf.d/60-dmic-clean.conf`
- `~/.config/pipewire/pipewire-pulse.conf.d/pipewire-pulse-rules.conf` (already existed: stops Teams, Slack and browsers from changing the mic volume)

The DMIC gain isn't stored in any of these files, so redo step 2 on each PC. On a different laptop, check the DMIC node name with `pactl list sources short`.

## 1. BT headsets: playback only (no HFP mic)
`~/.config/wireplumber/wireplumber.conf.d/50-bt-a2dp-only.conf`
```
# BT headset mics (HFP/HSP/LE) are telephone quality: playback only.
# ponytail: global, applies to every BT device. Per-device needs node rules + autoswitch=false.
monitor.bluez.properties = {
  bluez5.roles = [ a2dp_sink a2dp_source ]
}
```

## 2. DMIC gain: +20 dB → 0 dB
Do this after the restart, with WirePlumber running.
```
wpctl set-volume <dmic-id> 0.465   # = Dmic0 50 = 0 dB; check: amixer -c0 sget Dmic0
```
Use wpctl, not amixer: WirePlumber restores its own saved volume on restart and overwrites amixer changes.

## 3. (Optional, not applied) front mic pair only
Use this if channels 3 and 4 are dead or noisy. To check, record with `pw-record --target <DMIC> --channels 4 /tmp/d.wav`, then run `ffmpeg -i /tmp/d.wav -af astats -f null -` (gives stats per channel).

`~/.config/wireplumber/wireplumber.conf.d/51-dmic-front-pair.conf`
```
monitor.alsa.rules = [
  {
    matches = [ { node.name = "alsa_input.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Mic1__source" } ]
    actions = { update-props = { audio.channels = 2, audio.position = [ FL FR ] } }
  }
]
```

## 4. Noise-suppressed source: "Laptop Mic (cleaned)"
Needs `pipewire-audio`, which provides `aec/libspa-aec-webrtc` and pulls in `webrtc-audio-processing-1`. There's nothing extra to install on Arch or Manjaro.

`~/.config/pipewire/pipewire.conf.d/60-dmic-clean.conf`
```
# "Laptop Mic (cleaned)": webrtc noise suppression + echo cancel on the built-in DMIC.
# Echo reference = monitor of the default sink (monitor.mode), so no extra sink appears.
# Needs: pipewire-audio (ships aec/libspa-aec-webrtc), which pulls in webrtc-audio-processing-1.
context.modules = [
  { name = libpipewire-module-echo-cancel
    args = {
      library.name   = aec/libspa-aec-webrtc
      monitor.mode   = true
      audio.channels = 1
      audio.position = [ MONO ]
      aec.args = {
        webrtc.high_pass_filter  = true
        webrtc.noise_suppression = true
        webrtc.extended_filter   = true
        webrtc.gain_control      = false   # Teams has its own AGC; two AGCs make the level pump up and down
      }
      capture.props = {
        node.name     = "capture.dmic_clean"
        target.object = "alsa_input.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Mic1__source"
        node.passive  = true
      }
      source.props = {
        node.name        = "dmic_clean"
        node.description = "Laptop Mic (cleaned)"
      }
    }
  }
]
```

## USB mic wins when plugged in
WirePlumber already ranks USB mics highest (USB 2100, headset jack 2000, built-in 1648). Set the default once with `wpctl set-default <usb-source-id>`. WirePlumber remembers it and switches back to it when you plug it in again; this was checked by unplugging and replugging.
In Teams and Slack, set the microphone to **Default**, not a specific device, so they follow the system default.

## Apply
```
systemctl --user restart pipewire pipewire-pulse wireplumber
```
Then reconnect the earbuds and do step 2.

## Check
- `wpctl status` shows no `bluez_input.*`, and "Laptop Mic (cleaned)" is listed.
- `pactl list cards | grep headset-head` prints nothing: the headsets have only A2DP profiles.
- `amixer -c0 sget Dmic0` shows 50 [0.00dB].
- `pactl get-default-source` shows the USB mic when it's plugged in.

## Undo
Delete the files above and restart the services. Then run `wpctl set-volume <dmic-id> 1.0` to put the gain back to +20 dB.
