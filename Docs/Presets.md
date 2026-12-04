# Presets

## Overview

Presets tune quality, speed, and output size for the `NVEncC` HEVC workflow.

Current preset families:

- `Archive`
- `Balanced`
- `Fast`
- `Storage`

Common rule:

- HDR and SDR share the same structural preset idea, but use separate `qvbrHdr` and `qvbrSdr` values.

## Archive

Maximum quality for long-term archive.

- `qvbrHdr = 18`
- `qvbrSdr = 19`
- `nvPreset = p7`
- `lookahead = 32`
- `multipass = 2pass-full`

## Balanced

Recommended default balance.

- `qvbrHdr = 19`
- `qvbrSdr = 20`
- `nvPreset = p5`
- `lookahead = 24`
- `multipass = 2pass-quarter`

## Fast

Faster encode with lower analysis cost.

- `qvbrHdr = 20`
- `qvbrSdr = 21`
- `nvPreset = p4`
- `lookahead = 8`
- `multipass = none`

## Storage

Higher compression for smaller files.

- `qvbrHdr = 21`
- `qvbrSdr = 28`
- `nvPreset = p5`
- `lookahead = 24`
- `multipass = 2pass-quarter`

## Minimum savings

The optional `savings` object in `presets.json` controls which validated results are kept when Smart Skip is enabled.

- `minPercent` sets the minimum reduction as a percentage of the source file size.
- `minMiB` sets the minimum reduction in MiB. If both thresholds are present, meeting either one is enough.
- `applyToSmallFiles` applies the thresholds to small modern files that Smart Skip would normally keep after encoding.

Archive, Balanced, and Fast require 3%. Storage requires 15% or 300 MiB and also checks small modern files. If a preset supplies neither threshold, the app uses `deleteOutputIfSavingsBelowPercent` from `smartskip.json`, with 3% as its default.

### Savings probe

Set `savings.probe.enabled` to control sample encoding before a full encode. Storage enables it with `minDurationSeconds` of 120 and `sampleSeconds` of 8. Other profiles default to disabled. The probe uses FFmpeg and ffprobe on SDR inputs in MP4, MOV, M4V, or MKV containers. A source must also be at least six sample lengths long.

The app encodes three excerpts using the selected encoder and profile. It reports an estimated total bitrate and file savings. It skips the full encode only if even the smallest measured bitrate, reduced by another 5%, misses both applicable savings thresholds. An uncertain or unavailable estimate proceeds to a full encode. Its result is still checked using the actual size.

Dry runs, forced encodes, disabled Smart Skip, and outputs protected from the savings cutoff bypass sample encoding.

## Notes

- Higher `qvbr` values generally reduce file size and also reduce quality.
- `Archive` is intended for minimum quality loss, not maximum size reduction.
- `Storage` is intended for stronger size reduction, but validation rules still apply.
- Smart Skip and validation are independent from preset descriptions.
