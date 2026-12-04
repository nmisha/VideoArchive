Import-Module "$PSScriptRoot\..\..\Modules\Config.psm1" -Force

Describe 'Config hardware detection' {
    It 'detects NVIDIA RTX adapters' {
        $adapters = @(
            [pscustomobject]@{ Name = 'Intel(R) UHD Graphics 770'; AdapterCompatibility = 'Intel Corporation' },
            [pscustomobject]@{ Name = 'NVIDIA GeForce RTX 3080 Ti'; AdapterCompatibility = 'NVIDIA' }
        )

        $result = Test-HasNvidiaRtxAdapter -Adapters $adapters

        $result | Should Be $true
    }

    It 'does not treat non-RTX NVIDIA adapters as RTX' {
        $adapters = @(
            [pscustomobject]@{ Name = 'NVIDIA GeForce GTX 1660'; AdapterCompatibility = 'NVIDIA' }
        )

        $result = Test-HasNvidiaRtxAdapter -Adapters $adapters

        $result | Should Be $false
    }

    It 'returns a hardware profile from supplied adapters' {
        $adapters = @(
            [pscustomobject]@{ Name = 'NVIDIA RTX A2000'; AdapterCompatibility = 'NVIDIA'; Status = 'OK' }
        )

        $profile = Get-VideoArchiveHardwareProfile -Adapters $adapters

        $profile.HasNvidiaRtx | Should Be $true
        $profile.Adapters.Count | Should Be 1
    }

    It 'returns an empty non-RTX profile when adapters are omitted' {
        Mock Get-CimInstance { @() } -ModuleName Config

        $profile = Get-VideoArchiveHardwareProfile

        $profile.HasNvidiaRtx | Should Be $false
        $profile.Adapters.Count | Should Be 0
    }

    It 'adds encoder prompt defaults when missing from config' {
        $tempRoot = Join-Path $env:TEMP ('VideoArchiveConfig_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
        try {
            @'
{
  "appName": "VideoArchive",
  "defaultPreset": "Balanced",
  "extensions": [".mp4"],
  "output": {
    "hdrSuffix": "_HDR_Encoded",
    "sdrSuffix": "_SDR_Encoded",
    "logsFolder": "Logs",
    "tempFolder": "Temp"
  },
  "metadata": {
    "copyAllMetadata": true,
    "preserveWindowsTimestamps": true,
    "fileTimestampMode": "captureDate"
  },
  "dates": {
    "timezoneMode": "none",
    "defaultTimezoneOffset": "+03:00",
    "preferFileNameOverFileSystemDates": true,
    "fileDateFallbackMode": "disabled",
    "setAllCommonDateTags": true,
    "strictDateMode": false
  },
  "encoder": {
    "defaultBackend": "auto",
    "defaultCodec": "hevc",
    "allowHdrAv1": false,
    "autoBackendOrder": ["nvenc", "qsv", "amf", "software"],
    "preferredGpu": 0
  },
  "tools": {
    "nvenc": "NVEncC/NVEncC64.exe",
    "exiftool": "ExifTool/exiftool.exe",
    "mediainfo": "MediaInfo/MediaInfo.exe"
  }
}
'@ | Set-Content -LiteralPath (Join-Path $tempRoot 'config.json') -Encoding utf8

            @'
{
  "Balanced": {
    "description": "Recommended balance"
  }
}
'@ | Set-Content -LiteralPath (Join-Path $tempRoot 'presets.json') -Encoding utf8

            '{}' | Set-Content -LiteralPath (Join-Path $tempRoot 'smartskip.json') -Encoding utf8
            '{}' | Set-Content -LiteralPath (Join-Path $tempRoot 'devices.json') -Encoding utf8

            $config = Import-VideoArchiveConfig -ProjectRoot $tempRoot -PresetName 'Balanced'

            $config.Encoder.detectHardwareOnStartup | Should Be $true
            $config.Encoder.alwaysPromptEncoderChoiceWithoutRtx | Should Be $true
            $config.Encoder.alwaysPromptEncoderChoice | Should Be $false
            $config.Output.Container | Should Be 'mp4'
            $config.Audio.mode | Should Be 'copy'
            $config.Audio.aacBitrateKbps | Should Be 256
            $config.Dates.defaultTimezone | Should Be 'Europe/Moscow'
            $config.Dates.unknownTimezonePolicy | Should Be 'keepLocal'
            $config.Advanced.rotationMode | Should Be 'none'
            $config.Advanced.rotationDegrees | Should Be 0
            $config.SmartSkip.encodeSmallModernFiles | Should Be $false
            (@($config.SmartSkip.legacySourceExtensions) -contains '.mts') | Should Be $true
            $config.Savings.ProbeEnabled | Should Be $false
            $config.Savings.ProbeMinDurationSeconds | Should Be 120
            $config.Savings.ProbeSampleSeconds | Should Be 8

            $configPath = Join-Path $tempRoot 'config.json'
            $sourceBitrateConfig = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
            Add-Member -InputObject $sourceBitrateConfig -NotePropertyName audio -NotePropertyValue ([pscustomobject]@{ mode = 'aac'; aacBitrateKbps = 'source' })
            $sourceBitrateConfig | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $configPath -Encoding utf8
            $presetsPath = Join-Path $tempRoot 'presets.json'
            '{"Balanced":{"description":"Recommended balance","savings":{"probe":{"enabled":true,"minDurationSeconds":180,"sampleSeconds":10}}}}' |
                Set-Content -LiteralPath $presetsPath -Encoding utf8
            $config = Import-VideoArchiveConfig -ProjectRoot $tempRoot -PresetName 'Balanced'

            $config.Audio.mode | Should Be 'aac'
            $config.Audio.aacBitrateKbps | Should Be 'source'
            $config.Savings.ProbeEnabled | Should Be $true
            $config.Savings.ProbeMinDurationSeconds | Should Be 180
            $config.Savings.ProbeSampleSeconds | Should Be 10
        } finally {
            if (Test-Path -LiteralPath $tempRoot) {
                Remove-Item -LiteralPath $tempRoot -Recurse -Force
            }
        }
    }
}
