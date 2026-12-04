Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'Utils.psm1')

$script:EncoderOptionCache = @{}

function ConvertFrom-RigayaProgressLine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Line,

        [Parameter(Mandatory)]
        [TimeSpan]$Elapsed
    )

    $pattern = '^\[(?<percent>\d+(?:\.\d+)?)%\]\s+(?:(?<current>\d+)\/(?<total>\d+)|(?<currentOnly>\d+))\s+frames:\s+(?<fps>\d+(?:\.\d+)?)\s+fps,.*?remain\s+(?<remain>\d+:\d+:\d+)'
    $match = [regex]::Match($Line, $pattern)
    if (-not $match.Success) {
        return $null
    }

    $currentFrame = if ($match.Groups['current'].Success) {
        [int]$match.Groups['current'].Value
    } else {
        [int]$match.Groups['currentOnly'].Value
    }

    $totalFrames = $null
    $frameText = '{0} frames' -f $currentFrame
    if ($match.Groups['total'].Success) {
        $totalFrames = [int]$match.Groups['total'].Value
        $frameText = '{0}/{1} frames' -f $currentFrame, $totalFrames
    }

    [pscustomobject]@{
        Percent = [double]$match.Groups['percent'].Value
        PercentText = ('{0}%' -f $match.Groups['percent'].Value)
        CurrentFrame = $currentFrame
        TotalFrames = $totalFrames
        FrameText = $frameText
        Fps = [double]$match.Groups['fps'].Value
        FpsText = $match.Groups['fps'].Value
        RemainText = $match.Groups['remain'].Value
        Elapsed = $Elapsed
        ElapsedText = $Elapsed.ToString('hh\:mm\:ss')
        RawLine = $Line
    }
}

function ConvertTo-NullableDoubleValue {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $null
    }

    $match = [regex]::Match(($Value -replace ',', '.'), '\d+(?:\.\d+)?')
    if (-not $match.Success) {
        return $null
    }

    return [double]::Parse($match.Value, [System.Globalization.CultureInfo]::InvariantCulture)
}

function ConvertFrom-FfmpegProgressLine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Line,

        [Parameter(Mandatory)]
        [TimeSpan]$Elapsed,

        [Nullable[double]]$DurationSeconds
    )

    if ($Line -notmatch 'time=(?<time>\d+:\d+:\d+(?:\.\d+)?)') {
        return $null
    }

    try {
        $processed = [TimeSpan]::Parse($matches['time'], [System.Globalization.CultureInfo]::InvariantCulture)
    } catch {
        return $null
    }

    $fps = $null
    $fpsText = $null
    if ($Line -match 'fps=\s*(?<fps>\d+(?:\.\d+)?)') {
        $fps = ConvertTo-NullableDoubleValue -Value $matches['fps']
        $fpsText = $matches['fps']
    }

    $percent = $null
    $percentText = $null
    $remainText = $null
    if ($null -ne $DurationSeconds -and $DurationSeconds -gt 0) {
        $percent = [math]::Min(100, [math]::Round(($processed.TotalSeconds / $DurationSeconds) * 100, 1))
        $percentText = ('{0:N1}%' -f $percent)
        if ($processed.TotalSeconds -gt 0 -and $processed.TotalSeconds -lt $DurationSeconds) {
            $remainingSeconds = ($DurationSeconds - $processed.TotalSeconds) * ($Elapsed.TotalSeconds / $processed.TotalSeconds)
            if ($remainingSeconds -gt 0) {
                $remainText = [TimeSpan]::FromSeconds($remainingSeconds).ToString('hh\:mm\:ss')
            }
        }
    }

    [pscustomobject]@{
        Percent = $percent
        PercentText = $percentText
        CurrentFrame = $null
        TotalFrames = $null
        FrameText = $null
        Fps = $fps
        FpsText = $fpsText
        RemainText = $remainText
        Elapsed = $Elapsed
        ElapsedText = $Elapsed.ToString('hh\:mm\:ss')
        RawLine = $Line
    }
}

function Read-AppendedLines {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [int]$StartIndex
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject]@{
            Lines = @()
            NextIndex = $StartIndex
        }
    }

    $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8 -ErrorAction SilentlyContinue)
    $lineCount = @($lines).Count
    if ($lineCount -le $StartIndex) {
        return [pscustomobject]@{
            Lines = @()
            NextIndex = $lineCount
        }
    }

    return [pscustomobject]@{
        Lines = @($lines[$StartIndex..($lineCount - 1)])
        NextIndex = $lineCount
    }
}

function ConvertTo-WindowsCommandLineArgument {
    param(
        [AllowEmptyString()]
        [string]$Argument
    )

    if ($null -eq $Argument) {
        $Argument = ''
    }

    if ($Argument.Length -gt 0 -and $Argument -notmatch '[\s"]') {
        return $Argument
    }

    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append([char]'"')
    $backslashCount = 0

    foreach ($character in $Argument.ToCharArray()) {
        if ($character -eq [char]'\') {
            $backslashCount++
            continue
        }

        if ($character -eq [char]'"') {
            [void]$builder.Append([char]'\', (($backslashCount * 2) + 1))
            [void]$builder.Append([char]'"')
        } else {
            if ($backslashCount -gt 0) {
                [void]$builder.Append([char]'\', $backslashCount)
            }
            [void]$builder.Append($character)
        }

        $backslashCount = 0
    }

    if ($backslashCount -gt 0) {
        [void]$builder.Append([char]'\', ($backslashCount * 2))
    }
    [void]$builder.Append([char]'"')
    return $builder.ToString()
}

function ConvertTo-WindowsCommandLine {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Arguments
    )

    return (@($Arguments | ForEach-Object {
        ConvertTo-WindowsCommandLineArgument -Argument ([string]$_)
    }) -join ' ')
}

function Get-ArchiveOutputExtension {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$SourcePath,

        [ValidateSet('mp4', 'mkv', 'source')]
        [string]$Container = 'mp4'
    )

    if ($Container -eq 'source') {
        switch ([System.IO.Path]::GetExtension($SourcePath).ToLowerInvariant()) {
            '.mp4' { return '.mp4' }
            '.mov' { return '.mov' }
            '.m4v' { return '.m4v' }
            '.mkv' { return '.mkv' }
            default { return '.mkv' }
        }
    }

    return ".{0}" -f $Container.ToLowerInvariant()
}

function Get-OutputMovieTimescale {
    param([psobject]$VideoInfo, [string]$OutputFile)

    if ([IO.Path]::GetExtension($OutputFile) -notin @('.mp4', '.mov', '.m4v')) { return }
    $property = $VideoInfo.PSObject.Properties['MovieTimescale']
    if ($null -ne $property) { return $property.Value }
}

function Get-ArchiveAudioPolicy {
    param([psobject]$AudioConfig)

    $mode = if ($null -ne $AudioConfig -and $null -ne $AudioConfig.PSObject.Properties['mode']) { [string]$AudioConfig.mode } else { 'copy' }
    $bitrate = if ($null -ne $AudioConfig -and $null -ne $AudioConfig.PSObject.Properties['aacBitrateKbps']) { $AudioConfig.aacBitrateKbps } else { 256 }
    $useSourceBitrate = ([string]$bitrate -ieq 'source')
    return [pscustomobject]@{
        Mode = $mode.ToLowerInvariant()
        AacBitrateKbps = if ($useSourceBitrate) { $null } else { [int]$bitrate }
        UseSourceBitrate = $useSourceBitrate
        MissingSourceBitrateFallbackKbps = 256
    }
}

function Get-AacTrackBitrateKbps {
    param(
        [Parameter(Mandatory)][psobject]$AudioPolicy,
        [psobject]$AudioTrack
    )

    if (-not $AudioPolicy.UseSourceBitrate) {
        return [int]$AudioPolicy.AacBitrateKbps
    }

    if ($null -ne $AudioTrack -and $null -ne $AudioTrack.PSObject.Properties['BitrateKbps']) {
        $sourceBitrate = 0
        if ([int]::TryParse([string]$AudioTrack.BitrateKbps, [ref]$sourceBitrate) -and $sourceBitrate -gt 0) {
            return $sourceBitrate
        }
    }

    return [int]$AudioPolicy.MissingSourceBitrateFallbackKbps
}

function Test-EncoderOptionSupported {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ExecutablePath,

        [Parameter(Mandatory)]
        [string]$OptionName
    )

    if (-not $script:EncoderOptionCache.ContainsKey($ExecutablePath)) {
        $previousErrorActionPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $helpText = & $ExecutablePath --help 2>&1 | ForEach-Object { $_.ToString() } | Out-String
        } finally {
            $ErrorActionPreference = $previousErrorActionPreference
        }

        $script:EncoderOptionCache[$ExecutablePath] = if ([string]::IsNullOrWhiteSpace($helpText)) { '' } else { $helpText }
    }

    return $script:EncoderOptionCache[$ExecutablePath] -match "(?m)(^|[\s,])$([regex]::Escape($OptionName))(\s|,|$)"
}

function Resolve-EncodeOutputFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ExpectedOutputFile
    )

    if (Test-Path -LiteralPath $ExpectedOutputFile -PathType Leaf) {
        return $ExpectedOutputFile
    }

    $outputDirectory = Split-Path -Path $ExpectedOutputFile -Parent
    $expectedName = [System.IO.Path]::GetFileNameWithoutExtension($ExpectedOutputFile)
    $expectedExtension = [System.IO.Path]::GetExtension($ExpectedOutputFile)

    if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
        return $null
    }

    $candidates = @(
        Get-ChildItem -LiteralPath $outputDirectory -File -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Name -notlike '*_stdout_*' -and
                $_.Name -notlike '*_stderr_*'
            }
    )

    $exactBaseNameCandidates = @(
        $candidates | Where-Object {
            [System.IO.Path]::GetFileNameWithoutExtension($_.Name) -eq $expectedName
        }
    )

    if (@($exactBaseNameCandidates).Count -eq 1) {
        return $exactBaseNameCandidates[0].FullName
    }

    $sameExtensionCandidates = @(
        $candidates | Where-Object { $_.Extension -ieq $expectedExtension }
    )

    if (@($sameExtensionCandidates).Count -eq 1) {
        return $sameExtensionCandidates[0].FullName
    }

    return $null
}

function Get-AvailableEncoderBackends {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$Tools
    )

    $backends = @()
    if (-not [string]::IsNullOrWhiteSpace([string]$Tools.NvEnc) -and (Test-Path -LiteralPath $Tools.NvEnc -PathType Leaf)) { $backends += 'nvenc' }
    if (-not [string]::IsNullOrWhiteSpace([string]$Tools.QsvEnc) -and (Test-Path -LiteralPath $Tools.QsvEnc -PathType Leaf)) { $backends += 'qsv' }
    if (-not [string]::IsNullOrWhiteSpace([string]$Tools.AmfEnc) -and (Test-Path -LiteralPath $Tools.AmfEnc -PathType Leaf)) { $backends += 'amf' }
    if (-not [string]::IsNullOrWhiteSpace([string]$Tools.Ffmpeg) -and (Test-Path -LiteralPath $Tools.Ffmpeg -PathType Leaf)) { $backends += 'software' }
    return @($backends)
}

function Test-BackendSupportsCodec {
    param(
        [Parameter(Mandatory)]
        [string]$Backend,

        [Parameter(Mandatory)]
        [string]$Codec
    )

    switch ($Backend) {
        'nvenc' { return @('hevc', 'av1') -contains $Codec }
        'qsv' { return @('hevc', 'av1') -contains $Codec }
        'amf' { return @('hevc') -contains $Codec }
        'software' { return @('hevc') -contains $Codec }
        default { return $false }
    }
}

function Resolve-OutputCodec {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$VideoInfo,

        [Parameter(Mandatory)]
        [psobject]$EncoderConfig,

        [string]$RequestedCodec
    )

    $codec = if ([string]::IsNullOrWhiteSpace($RequestedCodec)) { [string]$EncoderConfig.defaultCodec } else { $RequestedCodec.ToLowerInvariant() }
    if ($codec -eq 'av1' -and $VideoInfo.IsHdr -and -not [bool]$EncoderConfig.allowHdrAv1) {
        return 'hevc'
    }

    return $codec
}

function Resolve-EncoderBackend {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$Tools,

        [Parameter(Mandatory)]
        [psobject]$EncoderConfig,

        [Parameter(Mandatory)]
        [string]$Codec,

        [string]$RequestedBackend
    )

    $available = Get-AvailableEncoderBackends -Tools $Tools
    if (@($available).Count -eq 0) {
        throw 'No available encoder backend was found.'
    }

    if (-not [string]::IsNullOrWhiteSpace($RequestedBackend) -and $RequestedBackend -ne 'auto') {
        if (-not ($available -contains $RequestedBackend)) {
            throw "Requested encoder backend '$RequestedBackend' is not available."
        }
        if (-not (Test-BackendSupportsCodec -Backend $RequestedBackend -Codec $Codec)) {
            throw "Encoder backend '$RequestedBackend' does not support codec '$Codec'."
        }
        return $RequestedBackend
    }

    $preferred = @([string[]]$EncoderConfig.autoBackendOrder)
    foreach ($backend in $preferred) {
        if (($available -contains $backend) -and (Test-BackendSupportsCodec -Backend $backend -Codec $Codec)) {
            return $backend
        }
    }

    foreach ($backend in $available) {
        if (Test-BackendSupportsCodec -Backend $backend -Codec $Codec) {
            return $backend
        }
    }

    throw "No available encoder backend supports codec '$Codec'."
}

function Get-RigayaExecutablePath {
    param(
        [Parameter(Mandatory)]
        [string]$Backend,

        [Parameter(Mandatory)]
        [psobject]$Tools
    )

    switch ($Backend) {
        'nvenc' { return $Tools.NvEnc }
        'qsv' { return $Tools.QsvEnc }
        'amf' { return $Tools.AmfEnc }
        default { throw "Backend '$Backend' is not a Rigaya backend." }
    }
}

function Get-X265PresetName {
    param([string]$NvPreset)

    switch ($NvPreset) {
        'p7' { return 'slower' }
        'p6' { return 'slow' }
        'p5' { return 'slow' }
        'p4' { return 'medium' }
        default { return 'medium' }
    }
}

function ConvertTo-FfmpegColorPrimaries {
    param([string]$Primaries)

    if ([string]::IsNullOrWhiteSpace($Primaries)) {
        return $null
    }

    if ($Primaries -match '2020') { return 'bt2020' }
    if ($Primaries -match '709') { return 'bt709' }
    if ($Primaries -match '601\s+PAL') { return 'bt470bg' }
    if ($Primaries -match '601\s+NTSC') { return 'smpte170m' }
    return $null
}

function ConvertTo-FfmpegColorTransfer {
    param([string]$Transfer)

    if ([string]::IsNullOrWhiteSpace($Transfer)) {
        return $null
    }

    if ($Transfer -match 'HLG|ARIB') { return 'arib-std-b67' }
    if ($Transfer -match '2084|PQ') { return 'smpte2084' }
    if ($Transfer -match '709') { return 'bt709' }
    return $null
}

function ConvertTo-FfmpegColorMatrix {
    param([string]$Matrix)

    if ([string]::IsNullOrWhiteSpace($Matrix)) {
        return $null
    }

    if ($Matrix -match '2020') { return 'bt2020nc' }
    if ($Matrix -match '709') { return 'bt709' }
    if ($Matrix -match '601') { return 'smpte170m' }
    return $null
}

function New-RigayaEncodeJob {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Backend,

        [Parameter(Mandatory)]
        [string]$InputFile,

        [Parameter(Mandatory)]
        [string]$OutputFile,

        [Parameter(Mandatory)]
        [psobject]$VideoInfo,

        [Parameter(Mandatory)]
        [psobject]$Tools,

        [Parameter(Mandatory)]
        [psobject]$Preset,

        [Parameter(Mandatory)]
        [psobject]$EncoderConfig,

        [Parameter(Mandatory)]
        [string]$Codec,

        [psobject]$AudioConfig,

        [ValidateSet(0, 90, 180, 270)]
        [int]$PhysicalRotation = 0
    )

    $qvbr = if ($VideoInfo.IsHdr) { [string]$Preset.qvbrHdr } else { [string]$Preset.qvbrSdr }
    $executablePath = Get-RigayaExecutablePath -Backend $Backend -Tools $Tools
    $args = @(
        '--avsw'
        '-i', $InputFile
        '-o', $OutputFile
        '--codec', $Codec
        '--preset', [string]$Preset.nvPreset
        '--qvbr', $qvbr
        '--lookahead', [string]$Preset.lookahead
        '--aq-strength', [string]$Preset.aqStrength
        '--bframes', [string]$Preset.bFrames
        '--ref', [string]$Preset.refFrames
        '--gop-len', 'auto'
        '--video-metadata', 'copy'
        '--chapter-copy'
        '--log-level', 'info'
        '--process-codepage', 'utf8'
    )

    $audioPolicy = Get-ArchiveAudioPolicy -AudioConfig $AudioConfig
    if (Test-EncoderOptionSupported -ExecutablePath $executablePath -OptionName '--avsync') {
        $args += @('--avsync', 'vfr')
        if (Test-EncoderOptionSupported -ExecutablePath $executablePath -OptionName '--timestamp-passthrough') {
            $args += '--timestamp-passthrough'
        }
    }

    $movieTimescale = Get-OutputMovieTimescale -VideoInfo $VideoInfo -OutputFile $OutputFile
    if ($movieTimescale -and (Test-EncoderOptionSupported -ExecutablePath $executablePath -OptionName '--mux-option')) {
        $args += @('--mux-option', "movie_timescale:$movieTimescale")
    }

    if ($audioPolicy.Mode -eq 'aac') {
        $args += @('--audio-codec', 'aac', '--audio-encode-other-codec-only')
        if ($audioPolicy.UseSourceBitrate) {
            $audioTracks = @($VideoInfo.AudioTracks)
            for ($audioIndex = 0; $audioIndex -lt $audioTracks.Count; $audioIndex++) {
                if ([string]$audioTracks[$audioIndex].Codec -ne 'AAC') {
                    $trackBitrate = Get-AacTrackBitrateKbps -AudioPolicy $audioPolicy -AudioTrack $audioTracks[$audioIndex]
                    $args += @('--audio-bitrate', ("{0}?{1}" -f ($audioIndex + 1), $trackBitrate))
                }
            }
        } else {
            $args += @('--audio-bitrate', [string]$audioPolicy.AacBitrateKbps)
        }
    } else {
        $args += '--audio-copy'
    }

    if ([string]$Preset.multipass -ne 'none' -and $Codec -eq 'hevc') {
        $args += @('--multipass', [string]$Preset.multipass)
    }

    if ([bool]$Preset.spatialAQ) { $args += '--aq' }
    if ([bool]$Preset.temporalAQ) { $args += '--aq-temporal' }
    if (-not [bool]$Preset.adaptiveI -and (Test-EncoderOptionSupported -ExecutablePath $executablePath -OptionName '--no-i-adapt')) { $args += '--no-i-adapt' }
    if (-not [bool]$Preset.adaptiveB -and (Test-EncoderOptionSupported -ExecutablePath $executablePath -OptionName '--no-b-adapt')) { $args += '--no-b-adapt' }
    if ([bool]$Preset.strictGop) { $args += '--strict-gop' }
    if ($PhysicalRotation -ne 0) { $args += @('--vpp-rotate', [string]$PhysicalRotation) }
    if ((Test-EncoderOptionSupported -ExecutablePath $executablePath -OptionName '--device')) {
        $args += @('--device', [string]$EncoderConfig.preferredGpu)
    }

    $colorRange = Get-VideoColorRange -VideoInfo $VideoInfo
    if ($colorRange -and (Test-EncoderOptionSupported -ExecutablePath $executablePath -OptionName '--colorrange')) {
        $args += @('--colorrange', $colorRange)
    }

    if ($VideoInfo.IsHdr) {
        if ($Codec -eq 'hevc') {
            $args += @('--profile', 'main10')
        }
        $args += @(
            '--output-depth', '10'
            '--transfer', 'auto'
            '--colorprim', 'auto'
            '--colormatrix', 'auto'
        )
    } else {
        if ($Codec -eq 'hevc') {
            $args += @('--profile', 'main')
        }
        $args += @('--output-depth', '8')
        $colorOptions = [ordered]@{
            Transfer = @{ Option = '--transfer'; Convert = 'ConvertTo-FfmpegColorTransfer' }
            Primaries = @{ Option = '--colorprim'; Convert = 'ConvertTo-FfmpegColorPrimaries' }
            Matrix = @{ Option = '--colormatrix'; Convert = 'ConvertTo-FfmpegColorMatrix' }
        }
        foreach ($field in $colorOptions.Keys) {
            $property = $VideoInfo.PSObject.Properties[$field]
            if ($property -and $property.Value) {
                $option = $colorOptions[$field]
                $value = & $option.Convert $property.Value
                if (-not $value -or $value -eq 'arib-std-b67') { $value = 'auto' }
                $args += @($option.Option, $value)
            }
        }
    }

    foreach ($optionalSwitch in @('--weightp', '--aud', '--repeat-headers')) {
        if (Test-EncoderOptionSupported -ExecutablePath $executablePath -OptionName $optionalSwitch) {
            $args += $optionalSwitch
        }
    }

    [pscustomobject]@{
        InputFile = $InputFile
        OutputFile = $OutputFile
        ExecutablePath = $executablePath
        Arguments = $args
        IsHdr = $VideoInfo.IsHdr
        PresetName = [string]$Preset.description
        Backend = $Backend
        Codec = $Codec
        TelemetryFormat = 'rigaya'
        EncoderLabel = [System.IO.Path]::GetFileName($executablePath)
        SourceDurationSeconds = $VideoInfo.DurationSeconds
        AudioMode = $audioPolicy.Mode
        PhysicalRotation = $PhysicalRotation
    }
}

function New-SoftwareEncodeJob {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$InputFile,

        [Parameter(Mandatory)]
        [string]$OutputFile,

        [Parameter(Mandatory)]
        [psobject]$VideoInfo,

        [Parameter(Mandatory)]
        [psobject]$Tools,

        [Parameter(Mandatory)]
        [psobject]$Preset,

        [psobject]$AudioConfig,

        [ValidateSet(0, 90, 180, 270)]
        [int]$PhysicalRotation = 0,

        [switch]$PhysicalRotationEnabled
    )

    $crf = if ($VideoInfo.IsHdr) { [string]$Preset.qvbrHdr } else { [string]$Preset.qvbrSdr }
    $x265Preset = Get-X265PresetName -NvPreset ([string]$Preset.nvPreset)
    $colorRange = Get-VideoColorRange -VideoInfo $VideoInfo
    $pixelFormat = if ($VideoInfo.IsHdr) {
        'yuv420p10le'
    } elseif ($colorRange -eq 'full') {
        'yuvj420p'
    } else {
        'yuv420p'
    }
    $args = @(
        '-hide_banner'
        '-y'
        '-copyts'
    )
    if ($PhysicalRotationEnabled) { $args += '-noautorotate' }
    $args += @(
        '-i', $InputFile
        '-map', '0'
        '-map_metadata', '0'
        '-map_chapters', '0'
        '-c:v', 'libx265'
        '-preset', $x265Preset
        '-fps_mode:v', 'passthrough'
        '-enc_time_base:v', 'demux'
        '-pix_fmt', $pixelFormat
        '-c:s', 'copy'
    )

    $audioPolicy = Get-ArchiveAudioPolicy -AudioConfig $AudioConfig
    $args += @('-c:a', 'copy')
    if ($audioPolicy.Mode -eq 'aac') {
        $audioTracks = @($VideoInfo.AudioTracks)
        for ($audioIndex = 0; $audioIndex -lt $audioTracks.Count; $audioIndex++) {
            if ([string]$audioTracks[$audioIndex].Codec -ne 'AAC') {
                $trackBitrate = Get-AacTrackBitrateKbps -AudioPolicy $audioPolicy -AudioTrack $audioTracks[$audioIndex]
                $args += @("-c:a:$audioIndex", 'aac', "-b:a:$audioIndex", ("{0}k" -f $trackBitrate))
            }
        }
    }

    $rotationFilter = switch ($PhysicalRotation) {
        90 { 'transpose=clock' }
        180 { 'hflip,vflip' }
        270 { 'transpose=cclock' }
        default { $null }
    }
    if ($null -ne $rotationFilter) { $args += @('-vf', $rotationFilter) }

    $colorPrimaries = ConvertTo-FfmpegColorPrimaries -Primaries $VideoInfo.Primaries
    $colorTransfer = ConvertTo-FfmpegColorTransfer -Transfer $VideoInfo.Transfer
    $colorMatrix = ConvertTo-FfmpegColorMatrix -Matrix $VideoInfo.Matrix
    $x265Params = @("crf=$crf", 'repeat-headers=1')
    if ($VideoInfo.IsHdr) { $x265Params += 'hdr10-opt=1' }
    if ($colorRange) {
        $args += @('-color_range', $colorRange)
        $x265Params += "range=$colorRange"
    }
    if ($colorPrimaries) {
        $args += @('-color_primaries', $colorPrimaries)
        $x265Params += "colorprim=$colorPrimaries"
    }
    if ($colorTransfer) {
        $args += @('-color_trc', $colorTransfer)
        $x265Params += "transfer=$colorTransfer"
    }
    if ($colorMatrix) {
        $args += @('-colorspace', $colorMatrix)
        $x265Params += "colormatrix=$colorMatrix"
    }

    $args += @('-x265-params', ($x265Params -join ':'))
    $movieTimescale = Get-OutputMovieTimescale -VideoInfo $VideoInfo -OutputFile $OutputFile
    if ($movieTimescale) { $args += @('-movie_timescale', [string]$movieTimescale) }
    $args += $OutputFile

    [pscustomobject]@{
        InputFile = $InputFile
        OutputFile = $OutputFile
        ExecutablePath = $Tools.Ffmpeg
        Arguments = $args
        IsHdr = $VideoInfo.IsHdr
        PresetName = [string]$Preset.description
        Backend = 'software'
        Codec = 'hevc'
        TelemetryFormat = 'ffmpeg'
        EncoderLabel = [System.IO.Path]::GetFileName($Tools.Ffmpeg)
        SourceDurationSeconds = $VideoInfo.DurationSeconds
        AudioMode = $audioPolicy.Mode
        PhysicalRotation = $PhysicalRotation
    }
}

function New-EncodeJob {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$InputFile,

        [Parameter(Mandatory)]
        [string]$OutputFile,

        [Parameter(Mandatory)]
        [psobject]$VideoInfo,

        [Parameter(Mandatory)]
        [psobject]$Tools,

        [Parameter(Mandatory)]
        [psobject]$Preset,

        [Parameter(Mandatory)]
        [psobject]$EncoderConfig,

        [psobject]$AudioConfig,

        [string]$RequestedBackend,

        [string]$RequestedCodec,

        [ValidateSet('none', 'metadata', 'physical')]
        [string]$RotationMode = 'none',

        [ValidateSet(0, 90, 180, 270)]
        [int]$PhysicalRotation = 0
    )

    if ($RotationMode -eq 'metadata') {
        return [pscustomobject]@{
            InputFile = $InputFile
            OutputFile = $OutputFile
            ExecutablePath = $null
            Arguments = @('copy', $InputFile, $OutputFile)
            IsHdr = $VideoInfo.IsHdr
            PresetName = [string]$Preset.description
            Backend = 'metadata'
            Codec = ([string]$VideoInfo.Codec).ToLowerInvariant()
            TelemetryFormat = 'copy'
            EncoderLabel = 'metadata copy'
            SourceDurationSeconds = $VideoInfo.DurationSeconds
            AudioMode = 'copy'
            Operation = 'copy'
            PhysicalRotation = 0
        }
    }

    $codec = Resolve-OutputCodec -VideoInfo $VideoInfo -EncoderConfig $EncoderConfig -RequestedCodec $RequestedCodec
    $backend = Resolve-EncoderBackend -Tools $Tools -EncoderConfig $EncoderConfig -Codec $codec -RequestedBackend $RequestedBackend

    switch ($backend) {
        'nvenc' { return New-RigayaEncodeJob -Backend $backend -InputFile $InputFile -OutputFile $OutputFile -VideoInfo $VideoInfo -Tools $Tools -Preset $Preset -EncoderConfig $EncoderConfig -Codec $codec -AudioConfig $AudioConfig -PhysicalRotation $PhysicalRotation }
        'qsv' { return New-RigayaEncodeJob -Backend $backend -InputFile $InputFile -OutputFile $OutputFile -VideoInfo $VideoInfo -Tools $Tools -Preset $Preset -EncoderConfig $EncoderConfig -Codec $codec -AudioConfig $AudioConfig -PhysicalRotation $PhysicalRotation }
        'amf' { return New-RigayaEncodeJob -Backend $backend -InputFile $InputFile -OutputFile $OutputFile -VideoInfo $VideoInfo -Tools $Tools -Preset $Preset -EncoderConfig $EncoderConfig -Codec $codec -AudioConfig $AudioConfig -PhysicalRotation $PhysicalRotation }
        'software' { return New-SoftwareEncodeJob -InputFile $InputFile -OutputFile $OutputFile -VideoInfo $VideoInfo -Tools $Tools -Preset $Preset -AudioConfig $AudioConfig -PhysicalRotation $PhysicalRotation -PhysicalRotationEnabled:($RotationMode -eq 'physical') }
        default { throw "Unsupported encoder backend '$backend'." }
    }
}

function Invoke-EncodeJob {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$Job,

        [switch]$DryRun,

        [scriptblock]$ProgressCallback
    )

    $outputDirectory = Split-Path -Path $Job.OutputFile -Parent
    if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
    }

    if ($DryRun) {
        return [pscustomobject]@{
            Success = $true
            ExitCode = 0
            OutputFile = $Job.OutputFile
            Duration = [TimeSpan]::Zero
            CommandLine = @($Job.Arguments) -join ' '
            Log = 'Dry run'
            Backend = $Job.Backend
            Codec = $Job.Codec
        }
    }

    $operation = if ($null -ne $Job.PSObject.Properties['Operation']) { [string]$Job.Operation } else { 'encode' }
    if ($operation -eq 'copy') {
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        Copy-Item -LiteralPath $Job.InputFile -Destination $Job.OutputFile -Force
        $stopwatch.Stop()
        return [pscustomobject]@{
            Success = $true
            ExitCode = 0
            OutputFile = $Job.OutputFile
            Duration = $stopwatch.Elapsed
            CommandLine = "copy `"$($Job.InputFile)`" `"$($Job.OutputFile)`""
            Log = 'Streams copied without re-encoding'
            Backend = $Job.Backend
            Codec = $Job.Codec
        }
    }

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $arguments = @($Job.Arguments)
    $argumentLine = ConvertTo-WindowsCommandLine -Arguments $arguments
    $logBuilder = New-Object System.Text.StringBuilder
    $stdoutPath = Join-Path -Path $outputDirectory -ChildPath ('encoder_stdout_{0}.log' -f [guid]::NewGuid().ToString('N'))
    $stderrPath = Join-Path -Path $outputDirectory -ChildPath ('encoder_stderr_{0}.log' -f [guid]::NewGuid().ToString('N'))
    $stdoutIndex = 0
    $stderrIndex = 0
    $process = $null

    try {
        $process = Start-Process -FilePath $Job.ExecutablePath `
            -ArgumentList $argumentLine `
            -RedirectStandardOutput $stdoutPath `
            -RedirectStandardError $stderrPath `
            -NoNewWindow `
            -PassThru

        while (-not $process.HasExited) {
            $stdoutUpdate = Read-AppendedLines -Path $stdoutPath -StartIndex $stdoutIndex
            $stderrUpdate = Read-AppendedLines -Path $stderrPath -StartIndex $stderrIndex

            foreach ($streamUpdate in @($stdoutUpdate, $stderrUpdate)) {
                foreach ($line in $streamUpdate.Lines) {
                    if ([string]::IsNullOrWhiteSpace($line)) {
                        continue
                    }

                    [void]$logBuilder.AppendLine($line)
                    if ($null -ne $ProgressCallback) {
                        $telemetry = switch ($Job.TelemetryFormat) {
                            'ffmpeg' { ConvertFrom-FfmpegProgressLine -Line $line -Elapsed $stopwatch.Elapsed -DurationSeconds $Job.SourceDurationSeconds }
                            default { ConvertFrom-RigayaProgressLine -Line $line -Elapsed $stopwatch.Elapsed }
                        }
                        if ($null -ne $telemetry) {
                            & $ProgressCallback $telemetry
                        }
                    }
                }
            }

            $stdoutIndex = $stdoutUpdate.NextIndex
            $stderrIndex = $stderrUpdate.NextIndex
            Start-Sleep -Milliseconds 500
        }

        $process.WaitForExit()
        $process.Refresh()

        $stdoutUpdate = Read-AppendedLines -Path $stdoutPath -StartIndex $stdoutIndex
        $stderrUpdate = Read-AppendedLines -Path $stderrPath -StartIndex $stderrIndex
        foreach ($streamUpdate in @($stdoutUpdate, $stderrUpdate)) {
            foreach ($line in $streamUpdate.Lines) {
                if (-not [string]::IsNullOrWhiteSpace($line)) {
                    [void]$logBuilder.AppendLine($line)
                }
            }
        }

        $exitCode = [int]$process.ExitCode
    } finally {
        $stopwatch.Stop()
        if ($null -ne $process) {
            $process.Dispose()
        }
        if (Test-Path -LiteralPath $stdoutPath) {
            Remove-Item -LiteralPath $stdoutPath -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $stderrPath) {
            Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue
        }
    }

    $hasLogError = $logBuilder.ToString() -match '(?m)^\s*Error:'
    $actualOutputFile = Resolve-EncodeOutputFile -ExpectedOutputFile $Job.OutputFile
    if ([string]::IsNullOrWhiteSpace($actualOutputFile)) {
        $directoryListing = if (Test-Path -LiteralPath $outputDirectory -PathType Container) {
            (Get-ChildItem -LiteralPath $outputDirectory -File -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name) -join ', '
        } else {
            '<missing output directory>'
        }

        throw ("{0} finished with exit code {1} but output file was not found. Expected='{2}'. Directory='{3}'. Files=[{4}]. Log: {5}" -f $Job.EncoderLabel, $exitCode, $Job.OutputFile, $outputDirectory, $directoryListing, $logBuilder.ToString().Trim())
    }

    [pscustomobject]@{
        Success = (($exitCode -eq 0) -and (-not $hasLogError))
        ExitCode = $exitCode
        OutputFile = $actualOutputFile
        Duration = $stopwatch.Elapsed
        CommandLine = $argumentLine
        Log = $logBuilder.ToString().Trim()
        Backend = $Job.Backend
        Codec = $Job.Codec
    }
}

function Get-EncodedSavingsEstimate {
    param([psobject]$Job, [psobject]$Tools, [string]$TempFolder, [double]$SampleSeconds, [double]$MinDurationSeconds, [scriptblock]$OnStart)

    if (-not $Tools.Ffmpeg -or -not $Tools.Ffprobe -or
        -not (Test-Path -LiteralPath $Tools.Ffmpeg -PathType Leaf) -or
        -not (Test-Path -LiteralPath $Tools.Ffprobe -PathType Leaf)) { return }

    $sourceExtension = [IO.Path]::GetExtension($Job.InputFile)
    if ($sourceExtension -notin @('.mp4', '.mov', '.m4v', '.mkv')) { return }

    $probeFormat = @('-v', 'error', '-show_entries', 'format=duration', '-of', 'json')
    $sourceInfo = Invoke-VideoArchiveJsonTool -ExecutablePath $Tools.Ffprobe -Arguments ($probeFormat + $Job.InputFile) -Operation 'Savings probe source duration' | ConvertFrom-Json
    $duration = [double]$sourceInfo.format.duration
    if ($duration -lt [math]::Max($MinDurationSeconds, 6 * $SampleSeconds)) { return }

    if ($OnStart) { & $OnStart }
    $folder = Join-Path $TempFolder ('savings-' + [guid]::NewGuid().ToString('N'))
    $null = [IO.Directory]::CreateDirectory($folder)
    $rates = [Collections.Generic.List[double]]::new()
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $previousKeyframe = $null
    try {
        foreach ($position in @(0.1, 0.5, 0.85)) {
            $start = (($duration - $SampleSeconds) * $position).ToString('0.######', $culture)
            $length = $SampleSeconds.ToString('0.######', $culture)
            $keyframeOptions = @('-v', 'error', '-select_streams', 'V:0', '-read_intervals', "$start%+#1", '-show_entries', 'packet=pts,flags', '-of', 'json', $Job.InputFile)
            $keyframeInfo = Invoke-VideoArchiveJsonTool -ExecutablePath $Tools.Ffprobe -Arguments $keyframeOptions -Operation 'Savings probe keyframe' | ConvertFrom-Json
            $keyframe = @($keyframeInfo.packets)[0]
            if ($keyframe.flags -notmatch 'K' -or $previousKeyframe -eq $keyframe.pts) { return }
            $previousKeyframe = $keyframe.pts

            $inputClip = Join-Path $folder ("input-{0}{1}" -f $rates.Count, $sourceExtension)
            $outputClip = Join-Path $folder ("output-{0}{1}" -f $rates.Count, [IO.Path]::GetExtension($Job.OutputFile))
            $cut = @('-v', 'error', '-nostdin', '-ss', $start, '-noaccurate_seek', '-i', $Job.InputFile, '-t', $length,
                '-map', '0:V:0', '-map', '0:a?', '-c', 'copy', '-avoid_negative_ts', 'make_zero', $inputClip)
            $cutLog = & $Tools.Ffmpeg @cut 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) { throw "Savings probe clip extraction failed: $cutLog" }

            $clipJob = $Job.PSObject.Copy()
            $clipJob.InputFile = $inputClip
            $clipJob.OutputFile = $outputClip
            $clipJob.SourceDurationSeconds = $SampleSeconds
            $clipJob.Arguments = @(foreach ($argument in $Job.Arguments) {
                if ($argument -ceq $Job.InputFile) { $inputClip }
                elseif ($argument -ceq $Job.OutputFile) { $outputClip }
                else { $argument }
            })
            $result = Invoke-EncodeJob -Job $clipJob
            if (-not $result.Success) { throw "Savings probe encode failed: $($result.Log)" }
            $clipInfo = Invoke-VideoArchiveJsonTool -ExecutablePath $Tools.Ffprobe -Arguments ($probeFormat + $result.OutputFile) -Operation 'Savings probe output duration' | ConvertFrom-Json
            $clipDuration = [double]$clipInfo.format.duration
            if ($clipDuration -lt 0.5 * $SampleSeconds -or $clipDuration -gt 2 * $SampleSeconds) { return }
            $rates.Add((Get-Item -LiteralPath $result.OutputFile).Length / $clipDuration)
        }

        $averageRate = ($rates | Measure-Object -Average).Average
        $lowestRate = ($rates | Measure-Object -Minimum).Minimum
        [pscustomobject]@{
            OutputBytes = [long][math]::Ceiling($averageRate * $duration)
            BitrateMbps = [math]::Round($averageRate * 8 / 1e6, 2)
            OptimisticBytes = [long][math]::Ceiling($lowestRate * $duration * 0.95)
        }
    } finally {
        Get-ChildItem -LiteralPath $folder -File -Force | Remove-Item -Force
        Remove-Item -LiteralPath $folder -Force
    }
}

Export-ModuleMember -Function Get-ArchiveOutputExtension, New-EncodeJob, ConvertFrom-RigayaProgressLine, ConvertFrom-FfmpegProgressLine, Get-AvailableEncoderBackends, Resolve-OutputCodec, Resolve-EncoderBackend, Invoke-EncodeJob, Get-EncodedSavingsEstimate
