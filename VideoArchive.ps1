param(
    [string]$InputPath,
    [string]$Preset,
    [switch]$Force,
    [switch]$NoSmartSkip,
    [switch]$DryRun,
    [switch]$Resume,
    [string]$ResumeFrom,
    [ValidateSet('failed', 'unfinished', 'all')]
    [string]$ResumeMode = 'unfinished',
    [ValidateSet('auto', 'nvenc', 'qsv', 'amf', 'software')]
    [string]$EncoderBackend = 'auto',
    [ValidateSet('auto', 'hevc', 'av1')]
    [string]$OutputCodec = 'auto',
    [ValidateSet('config', 'none', 'metadata', 'physical')]
    [string]$RotationMode = 'config',
    [ValidateSet('config', '0', '90', '180', '270')]
    [string]$RotationDegrees = 'config',
    [string]$TimeShift
)

[Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$moduleRoot = Join-Path -Path $projectRoot -ChildPath 'Modules'

$requiredModules = @(
    'Config.psm1',
    'Scanner.psm1',
    'TimeShift.psm1',
    'MediaAnalyzer.psm1',
    'DecisionEngine.psm1',
    'Encoder.psm1',
    'DateResolver.psm1',
    'Resume.psm1',
    'Metadata.psm1',
    'Logger.psm1',
    'ConsoleUI.psm1',
    'Validator.psm1'
)

foreach ($module in $requiredModules) {
    Import-Module (Join-Path -Path $moduleRoot -ChildPath $module) -Force
}

$script:VideoArchivePresetName = $null
$script:VideoArchiveEncoderBackend = $null
$script:VideoArchiveOutputCodec = $null
$script:VideoArchiveAudioMode = $null

function Get-ResultClassForAction {
    param([string]$Action)

    switch ($Action) {
        'Encoded' { return 'Success' }
        'Failed' { return 'Failed' }
        'DryRun' { return 'Planned' }
        'Skip' { return 'Skipped' }
        default { return 'Unknown' }
    }
}

function Get-CaptureDateRecordText {
    param([psobject]$CaptureDateResult)

    if ($null -eq $CaptureDateResult -or -not $CaptureDateResult.Success) { return $null }
    if ($null -ne $CaptureDateResult.PSObject.Properties['HasTimezone'] -and $CaptureDateResult.HasTimezone) {
        return $CaptureDateResult.DateTimeOffset.ToString('yyyy-MM-ddTHH:mm:sszzz')
    }
    return $CaptureDateResult.DateTime.ToString('yyyy-MM-ddTHH:mm:ss')
}

function Get-SkipCategoryFromContext {
    param(
        [string]$Action,
        [string]$Reason
    )

    if ($Action -ne 'Skip' -or [string]::IsNullOrWhiteSpace($Reason)) {
        return $null
    }

    if ($Reason -match 'Output already exists') { return 'ExistingOutput' }
    if ($Reason -match 'Savings .* below threshold') { return 'SavingsBelowThreshold' }
    if ($Reason -match 'below threshold') { return 'SmartSkip' }
    if ($Reason -match 'smaller than') { return 'SmartSkip' }
    if ($Reason -match 'AV1 source skipped') { return 'SmartSkip' }
    if ($Reason -match 'strict date mode') { return 'StrictDateMode' }
    if ($Reason -match 'Already completed in resume log') { return 'ResumeCompleted' }
    if ($Reason -match 'No failed resume record') { return 'ResumeNoFailedRecord' }
    if ($Reason -match "not 'Failed'") { return 'ResumeNotFailed' }

    return 'GeneralSkip'
}

function New-VideoArchiveRecord {
    param(
        [string]$SourcePath,
        [string]$OutputPath,
        [string]$Action,
        [string]$Reason,
        [string]$OutputGroup,
        [string]$Codec,
        [Nullable[double]]$BitrateMbps,
        [bool]$IsHdr,
        [string]$HdrType,
        [Nullable[double]]$SourceSizeMb,
        [Nullable[double]]$OutputSizeMb,
        [Nullable[double]]$SavingsPercent,
        [bool]$ValidationPassed,
        [string]$ValidationWarnings,
        [string]$ValidationErrors,
        [string]$Duration,
        [bool]$DryRunFlag,
        [string]$HdrTypeSource,
        [string]$HdrTypeOutput,
        [Nullable[int]]$SourceWidth,
        [Nullable[int]]$SourceHeight,
        [Nullable[int]]$OutputWidth,
        [Nullable[int]]$OutputHeight,
        [string]$SourceTransfer,
        [string]$OutputTransfer,
        [string]$SourcePrimaries,
        [string]$OutputPrimaries,
        [Nullable[int]]$SourceBitDepth,
        [Nullable[int]]$OutputBitDepth,
        [string]$CaptureDate,
        [string]$CaptureDateSource,
        [string]$CaptureDatePattern,
        [bool]$CaptureDateRecognized = $false,
        [string]$CaptureDateWarnings,
        [bool]$StrictDateMode = $false,
        [bool]$DateValidationSuccess = $false,
        [string]$ResultClass,
        [string]$SkipCategory,
        [string]$PresetName,
        [Nullable[long]]$SourceFileSizeBytes,
        [string]$SourceLastWriteTimeUtc,
        [string]$SourceCreationTimeUtc,
        [Nullable[long]]$OutputFileSizeBytes,
        [string]$EncoderBackend,
        [string]$OutputCodec,
        [string]$MetadataSidecarPath,
        [string]$AudioMode
    )

    if ([string]::IsNullOrWhiteSpace($ResultClass)) {
        $ResultClass = Get-ResultClassForAction -Action $Action
    }

    if ([string]::IsNullOrWhiteSpace($SkipCategory)) {
        $SkipCategory = Get-SkipCategoryFromContext -Action $Action -Reason $Reason
    }

    if ([string]::IsNullOrWhiteSpace($PresetName)) {
        $PresetName = $script:VideoArchivePresetName
    }

    if ([string]::IsNullOrWhiteSpace($EncoderBackend)) {
        $EncoderBackend = $script:VideoArchiveEncoderBackend
    }

    if ([string]::IsNullOrWhiteSpace($OutputCodec)) {
        $OutputCodec = $script:VideoArchiveOutputCodec
    }

    if ([string]::IsNullOrWhiteSpace($AudioMode)) {
        $AudioMode = $script:VideoArchiveAudioMode
    }

    if (($null -eq $SourceFileSizeBytes -or [string]::IsNullOrWhiteSpace($SourceLastWriteTimeUtc) -or [string]::IsNullOrWhiteSpace($SourceCreationTimeUtc)) -and -not [string]::IsNullOrWhiteSpace($SourcePath) -and (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
        $sourceItem = Get-Item -LiteralPath $SourcePath
        if ($null -eq $SourceFileSizeBytes) { $SourceFileSizeBytes = $sourceItem.Length }
        if ([string]::IsNullOrWhiteSpace($SourceLastWriteTimeUtc)) { $SourceLastWriteTimeUtc = $sourceItem.LastWriteTimeUtc.ToString('o') }
        if ([string]::IsNullOrWhiteSpace($SourceCreationTimeUtc)) { $SourceCreationTimeUtc = $sourceItem.CreationTimeUtc.ToString('o') }
    }

    if ($null -eq $OutputFileSizeBytes -and -not [string]::IsNullOrWhiteSpace($OutputPath) -and (Test-Path -LiteralPath $OutputPath -PathType Leaf)) {
        $OutputFileSizeBytes = (Get-Item -LiteralPath $OutputPath).Length
    }

    if ([string]::IsNullOrWhiteSpace($MetadataSidecarPath) -and -not [string]::IsNullOrWhiteSpace($OutputPath) -and [System.IO.Path]::GetExtension($OutputPath) -ieq '.mkv') {
        $candidateSidecarPath = [System.IO.Path]::ChangeExtension($OutputPath, '.metadata.json')
        if (Test-Path -LiteralPath $candidateSidecarPath -PathType Leaf) {
            $MetadataSidecarPath = $candidateSidecarPath
        }
    }

    [pscustomobject][ordered]@{
        Timestamp = Get-Date -Format 's'
        SourcePath = $SourcePath
        OutputPath = $OutputPath
        Action = $Action
        Reason = $Reason
        OutputGroup = $OutputGroup
        Codec = $Codec
        BitrateMbps = $BitrateMbps
        IsHdr = $IsHdr
        HdrType = $HdrType
        SourceSizeMb = $SourceSizeMb
        OutputSizeMb = $OutputSizeMb
        SavingsPercent = $SavingsPercent
        ValidationSuccess = $ValidationPassed
        ValidationWarnings = $ValidationWarnings
        ValidationErrors = $ValidationErrors
        Duration = $Duration
        DryRun = $DryRunFlag
        HdrTypeSource = $HdrTypeSource
        HdrTypeOutput = $HdrTypeOutput
        SourceWidth = $SourceWidth
        SourceHeight = $SourceHeight
        OutputWidth = $OutputWidth
        OutputHeight = $OutputHeight
        SourceTransfer = $SourceTransfer
        OutputTransfer = $OutputTransfer
        SourcePrimaries = $SourcePrimaries
        OutputPrimaries = $OutputPrimaries
        SourceBitDepth = $SourceBitDepth
        OutputBitDepth = $OutputBitDepth
        CaptureDate = $CaptureDate
        CaptureDateSource = $CaptureDateSource
        CaptureDatePattern = $CaptureDatePattern
        CaptureDateRecognized = $CaptureDateRecognized
        CaptureDateWarnings = $CaptureDateWarnings
        StrictDateMode = $StrictDateMode
        DateValidationSuccess = $DateValidationSuccess
        ResultClass = $ResultClass
        SkipCategory = $SkipCategory
        PresetName = $PresetName
        SourceFileSizeBytes = $SourceFileSizeBytes
        SourceLastWriteTimeUtc = $SourceLastWriteTimeUtc
        SourceCreationTimeUtc = $SourceCreationTimeUtc
        OutputFileSizeBytes = $OutputFileSizeBytes
        EncoderBackend = $EncoderBackend
        OutputCodec = $OutputCodec
        MetadataSidecarPath = $MetadataSidecarPath
        AudioMode = $AudioMode
    }
}

function Get-OutputRoots {
    param(
        [Parameter(Mandatory)]
        [string]$ResolvedInputPath,

        [Parameter(Mandatory)]
        [psobject]$Config
    )

    $item = Get-Item -LiteralPath $ResolvedInputPath
    $baseRoot = if ($item.PSIsContainer) { $item.FullName.TrimEnd('\') } else { $item.DirectoryName.TrimEnd('\') }

    [pscustomobject]@{
        HDR = $baseRoot + $Config.Output.HdrSuffix
        SDR = $baseRoot + $Config.Output.SdrSuffix
    }
}

function Get-TempOutputPath {
    param(
        [Parameter(Mandatory)]
        [string]$FinalOutputPath,

        [Parameter(Mandatory)]
        [string]$RunId
    )

    $directory = Split-Path -Path $FinalOutputPath -Parent
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($FinalOutputPath)
    $extension = [System.IO.Path]::GetExtension($FinalOutputPath)
    $tempName = '{0}_va_tmp_{1}{2}' -f $baseName, $RunId, $extension
    return Join-Path -Path $directory -ChildPath $tempName
}

function Remove-IfExists {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return
    }

    if (Test-Path -LiteralPath $Path) {
        try {
            Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
        } catch [System.IO.IOException] {
            Write-VideoArchiveStatus -Message ("Warning: temporary file is locked and could not be removed yet: {0}" -f $Path) -Level Warn
        } catch {
            throw
        }
    }
}

function Normalize-InputPath {
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $normalized = $Path.Trim()
    $normalized = $normalized.Trim('"')

    if ([string]::IsNullOrWhiteSpace($normalized)) {
        return $normalized
    }

    $isDriveRoot = $normalized -match '^[a-zA-Z]:\\$'
    $isUncRoot = $normalized -match '^\\\\[^\\]+\\[^\\]+\\$'
    if (-not $isDriveRoot -and -not $isUncRoot) {
        $normalized = $normalized.TrimEnd('\')
    }

    return $normalized
}

function Get-ReadableErrorMessage {
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    $candidates = @(
        $ErrorRecord.Exception.Message
        $ErrorRecord.CategoryInfo.Reason
        $ErrorRecord.ToString()
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }

    foreach ($candidate in $candidates) {
        $normalized = (($candidate -split "`r?`n") | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join ' | '
        if (-not [string]::IsNullOrWhiteSpace($normalized) -and $normalized -notmatch '^-{10,}$') {
            return $normalized
        }
    }

    return 'Unknown error'
}

try {
    if (-not [string]::IsNullOrWhiteSpace($TimeShift) -and [string]::IsNullOrWhiteSpace($Preset)) {
        $Preset = (Get-VideoArchivePresetCatalog -ProjectRoot $projectRoot).DefaultPreset
    }
    if ([string]::IsNullOrWhiteSpace($Preset)) {
        $presetCatalog = Get-VideoArchivePresetCatalog -ProjectRoot $projectRoot
        $menuSelection = Select-VideoArchiveMainMenu -PresetCatalog $presetCatalog
        $Preset = $menuSelection.PresetName
        if ($menuSelection.Mode -eq 'advanced') {
            if ($menuSelection.Advanced.Operation -eq 'timeShift') {
                $TimeShift = [string]$menuSelection.Advanced.TimeShift
                if ([string]::IsNullOrWhiteSpace($TimeShift)) { throw 'Time shift is required.' }
            } else {
            $RotationMode = [string]$menuSelection.Advanced.RotationMode
            $RotationDegrees = [string]$menuSelection.Advanced.RotationDegrees
            }
            $InputPath = [string]$menuSelection.Advanced.InputPath
        }
    }

    $config = Import-VideoArchiveConfig -ProjectRoot $projectRoot -PresetName $Preset
    if (-not [string]::IsNullOrWhiteSpace($TimeShift)) {
        $shift = ConvertTo-VideoTimeShift -Value $TimeShift
        $shiftInputPath = Normalize-InputPath -Path $InputPath
        if (-not (Test-Path -LiteralPath $shiftInputPath)) { throw 'Time shift requires an existing video file or folder.' }
        foreach ($toolPath in @($config.Tools.Ffmpeg, $config.Tools.ExifTool)) {
            if ([string]::IsNullOrWhiteSpace($toolPath) -or -not (Test-Path -LiteralPath $toolPath -PathType Leaf)) {
                throw "Time shift requires FFmpeg and ExifTool. Missing tool: $toolPath"
            }
        }
        $inputItem = Get-Item -LiteralPath $shiftInputPath
        $folder = if ($inputItem.PSIsContainer) { $inputItem.FullName.TrimEnd('\') } else { $inputItem.DirectoryName.TrimEnd('\') }
        if ($folder -match '^[a-zA-Z]:$') { throw 'Select a file or folder below the drive root for time shift.' }
        $outputRoot = $folder + '_TimeShifted'
        $failures = 0
        $files = @(Get-VideoFiles -InputPath $shiftInputPath -Extensions $config.Extensions)
        foreach ($file in $files) {
            $temp = $null
            try {
                $date = Resolve-VideoCaptureDate -Path $file.Path -ExifToolPath $config.Tools.ExifTool -DateConfig $config.Dates
                if (-not $date.Success) { throw 'Capture date could not be determined; file left unchanged.' }
                $date.DateTime = $date.DateTime.Add($shift)
                if ($date.HasTimezone) { $date.DateTimeOffset = $date.DateTimeOffset.Add($shift) }
                $destination = Join-Path $outputRoot $file.RelativePath
                # Other containers may not store a capture date reliably; use Matroska.
                if ($file.Extension -notin @('.mp4', '.mov', '.m4v', '.mkv')) { $destination += '.mkv' }
                if (Test-Path -LiteralPath $destination) { throw "Output already exists: $destination" }
                Write-Host ("{0}: {1} -> {2}" -f $file.RelativePath, $TimeShift, $date.DateTime.ToString('s'))
                if ($DryRun) { continue }
                $null = New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force
                $temp = Get-TempOutputPath -FinalOutputPath $destination -RunId ([guid]::NewGuid().ToString('N'))
                $dateText = if ($date.HasTimezone) { $date.DateTimeOffset.UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ') } else { $date.DateTime.ToString('s') }
                Invoke-TimeShiftRemux -SourcePath $file.Path -OutputPath $temp -CreationTime $dateText -FfmpegPath $config.Tools.Ffmpeg
                if ([IO.Path]::GetExtension($destination) -in @('.mp4', '.mov', '.m4v')) {
                    $null = Copy-VideoMetadata -SourceFile $file.Path -DestinationFile $temp -ExifToolPath $config.Tools.ExifTool
                    $null = Set-VideoCaptureDate -Path $temp -CaptureDate $date.DateTime -CaptureDateTimeOffset $date.DateTimeOffset -HasTimezone:$date.HasTimezone -Source $date.Source -ExifToolPath $config.Tools.ExifTool -SetAllCommonDateTags -CorrectOriginalDate
                    $verified = Resolve-VideoCaptureDate -Path $temp -ExifToolPath $config.Tools.ExifTool -DateConfig $config.Dates
                    if (-not $verified.Success -or [math]::Abs(($verified.DateTime - $date.DateTime).TotalSeconds) -gt 1) {
                        throw 'Capture date verification failed.'
                    }
                }
                Set-FileSystemTimestamps -SourceFile $file.Path -DestinationFile $temp -FileTimestampMode captureDate -CaptureDate $date.DateTime -CaptureDateTimeOffset $date.DateTimeOffset -HasTimezone:$date.HasTimezone
                Move-Item -LiteralPath $temp -Destination $destination -ErrorAction Stop
                Write-Host "Saved: $destination"
            } catch {
                $failures++
                Write-Warning ("{0}: {1}" -f $file.RelativePath, $_.Exception.Message)
            } finally {
                if ($temp -and (Test-Path -LiteralPath $temp)) { Remove-Item -LiteralPath $temp -Force }
            }
        }
        Write-Host ("Time shift finished. Files: {0}; failed: {1}; output: {2}" -f $files.Count, $failures, $outputRoot)
        if ($failures -gt 0) { throw "Time shift failed for $failures file(s)." }
        return
    }
    if ($RotationMode -eq 'config') { $RotationMode = [string]$config.Advanced.rotationMode }
    $resolvedRotationDegrees = if ($RotationDegrees -eq 'config') { [int]$config.Advanced.rotationDegrees } else { [int]$RotationDegrees }
    if ($RotationMode -eq 'none' -or $resolvedRotationDegrees -eq 0) {
        $RotationMode = 'none'
        $resolvedRotationDegrees = 0
    }
    $script:VideoArchivePresetName = $config.PresetName
    $script:VideoArchiveEncoderBackend = $EncoderBackend
    $script:VideoArchiveOutputCodec = $OutputCodec
    $script:VideoArchiveAudioMode = $config.Audio.mode
    Test-VideoArchiveTools -Config $config | Out-Null

    if ([string]::IsNullOrWhiteSpace($InputPath)) {
        $InputPath = Read-Host 'Enter file or folder path'
    }

    $InputPath = Normalize-InputPath -Path $InputPath

    if ([string]::IsNullOrWhiteSpace($InputPath)) {
        throw 'Input path is required.'
    }

    $hardwareProfile = [pscustomobject]@{
        Adapters = @()
        HasNvidiaRtx = $false
        DetectionAttempted = $false
        DetectionEnabled = [bool]$config.Encoder.detectHardwareOnStartup
    }
    $shouldEvaluateEncoderPrompt = ($EncoderBackend -eq 'auto' -and $OutputCodec -eq 'auto') -and (
        [bool]$config.Encoder.alwaysPromptEncoderChoice -or
        [bool]$config.Encoder.alwaysPromptEncoderChoiceWithoutRtx
    )
    if ($shouldEvaluateEncoderPrompt) {
        if ([bool]$config.Encoder.alwaysPromptEncoderChoice) {
            $shouldPromptEncoderChoice = $true
        } elseif ([bool]$config.Encoder.detectHardwareOnStartup) {
            $hardwareProfile = Get-VideoArchiveHardwareProfile
            Add-Member -InputObject $hardwareProfile -NotePropertyName DetectionAttempted -NotePropertyValue $true -Force
            Add-Member -InputObject $hardwareProfile -NotePropertyName DetectionEnabled -NotePropertyValue $true -Force
            $shouldPromptEncoderChoice = -not $hardwareProfile.HasNvidiaRtx
        } else {
            $shouldPromptEncoderChoice = $false
        }

        if ($shouldPromptEncoderChoice) {
            $availableBackends = Get-AvailableEncoderBackends -Tools $config.Tools
            $availableCodecs = @('hevc')
            if (@($availableBackends | Where-Object { $_ -in @('nvenc', 'qsv') }).Count -gt 0) {
                $availableCodecs += 'av1'
            }

            $encoderChoice = Select-VideoArchiveEncoderChoice -AvailableBackends $availableBackends -AvailableCodecs $availableCodecs -RecommendedBackend 'auto' -RecommendedCodec 'hevc'
            $EncoderBackend = $encoderChoice.Backend
            $OutputCodec = $encoderChoice.Codec
            $script:VideoArchiveEncoderBackend = $EncoderBackend
            $script:VideoArchiveOutputCodec = $OutputCodec
        }
    }

    $resolvedInputPath = [System.IO.Path]::GetFullPath($InputPath)
    $outputRoots = Get-OutputRoots -ResolvedInputPath $resolvedInputPath -Config $config

    $files = @(Get-VideoFiles -InputPath $resolvedInputPath -Extensions $config.Extensions)
    $resumeLogPath = $null
    $resumePlan = $null
    if ($Resume -or -not [string]::IsNullOrWhiteSpace($ResumeFrom)) {
        $resumeLogPath = Resolve-ResumeLogPath -LogRoot $config.Output.LogsFolder -ResumeFrom $ResumeFrom
        $resumePlan = Get-ResumePlan -Files $files -ResumeLogPath $resumeLogPath -ResumeMode $ResumeMode -PresetName $config.PresetName
        $files = @($resumePlan.ScheduledFiles)
    }

    $logger = Initialize-VideoArchiveLogger -LogRoot $config.Output.LogsFolder
    Show-VideoArchiveBanner -Config $config -RotationMode $RotationMode -RotationDegrees $resolvedRotationDegrees
    Write-VideoArchiveStatus -Message "Input : $resolvedInputPath"
    Write-VideoArchiveStatus -Message "Files : $(@($files).Count)"
    Write-VideoArchiveStatus -Message "Logs  : $($logger.TxtPath)"
    Write-VideoArchiveStatus -Message "Encoder Policy : backend=$EncoderBackend codec=$OutputCodec container=$($config.Output.Container) audio=$($config.Audio.mode) rotation=$RotationMode/$resolvedRotationDegrees"
    if ($hardwareProfile.DetectionAttempted -and $hardwareProfile.HasNvidiaRtx) {
        $rtxNames = @($hardwareProfile.Adapters | Where-Object { [string]$_.Name -match 'RTX' } | Select-Object -ExpandProperty Name)
        if (@($rtxNames).Count -gt 0) {
            Write-VideoArchiveStatus -Message ("Hardware : NVIDIA RTX detected ({0})" -f ($rtxNames -join ', '))
        }
    } elseif ($hardwareProfile.DetectionAttempted) {
        Write-VideoArchiveStatus -Message 'Hardware : NVIDIA RTX not detected' -Level Warn
    } elseif (-not $hardwareProfile.DetectionEnabled -and [bool]$config.Encoder.alwaysPromptEncoderChoiceWithoutRtx) {
        Write-VideoArchiveStatus -Message 'Hardware detection disabled: no RTX check at startup' -Level Warn
    }

    if ($null -ne $resumePlan) {
        Write-VideoArchiveStatus -Message "Resume: $resumeLogPath"
        Write-VideoArchiveStatus -Message "Resume Mode: $ResumeMode"
        Write-VideoArchiveStatus -Message "Resume Skipped: $(@($resumePlan.SkippedFiles).Count)"
    }

    Write-LogMessage -Logger $logger -Message "Run started. Input=$resolvedInputPath Preset=$($config.PresetName) Force=$Force NoSmartSkip=$NoSmartSkip DryRun=$DryRun Resume=$Resume ResumeFrom=$resumeLogPath ResumeMode=$ResumeMode EncoderBackend=$EncoderBackend OutputCodec=$OutputCodec OutputContainer=$($config.Output.Container) AudioMode=$($config.Audio.mode) RotationMode=$RotationMode RotationDegrees=$resolvedRotationDegrees"

    if (@($files).Count -eq 0) {
        $message = if ($null -ne $resumePlan) { 'No files scheduled after resume filtering.' } else { 'No supported video files found.' }
        Write-VideoArchiveStatus -Message $message -Level Warn
        Write-LogMessage -Logger $logger -Message $message
        exit 0
    }

    $summary = [pscustomobject]@{
        Encoded = 0
        Skipped = 0
        Failed = 0
        DryRun = 0
        ResumeSkipped = 0
        Hdr = 0
        Sdr = 0
        CaptureDateMetadata = 0
        CaptureDateFileName = 0
        CaptureDateMissing = 0
        TotalSourceMb = 0.0
        TotalOutputMb = 0.0
        TotalSavingsPercent = 0.0
        AverageEncodedSavingsPercent = 0.0
        FilesPerMinute = 0.0
        TotalElapsed = [TimeSpan]::Zero
    }

    if ($null -ne $resumePlan) {
        foreach ($resumeSkip in @($resumePlan.SkippedFiles)) {
            $summary.Skipped++
            $summary.ResumeSkipped++
            Write-DecisionStatus -Message ("[resume] {0} -> Skip ({1})" -f $resumeSkip.File.RelativePath, $resumeSkip.Reason) -Action Resume
            Write-LogRecord -Logger $logger -Record (New-VideoArchiveRecord `
                -SourcePath $resumeSkip.File.Path `
                -OutputPath $resumeSkip.OutputPath `
                -Action 'Skip' `
                -Reason $resumeSkip.Reason `
                -DryRunFlag $false `
                -CaptureDateRecognized $false `
                -StrictDateMode ([bool]$config.Dates.strictDateMode) `
                -DateValidationSuccess $false `
                -SkipCategory $resumeSkip.SkipCategory `
                -ResultClass 'Skipped' `
                -SourceFileSizeBytes $resumeSkip.File.SizeBytes `
                -SourceLastWriteTimeUtc $resumeSkip.File.LastWriteTimeUtc.ToString('o') `
                -SourceCreationTimeUtc $resumeSkip.File.CreationTimeUtc.ToString('o'))
        }
    }

    $totalSourceBytes = (@($files) | Measure-Object -Property SizeBytes -Sum).Sum
    $processedSourceBytes = 0L
    $encodedSourceBytes = 0L
    $encodedOutputBytes = 0L
    $encodedSavingsSum = 0.0
    $runStart = Get-Date
    $completedCount = 0

    $fileCount = @($files).Count
    for ($index = 0; $index -lt $fileCount; $index++) {
        $file = $files[$index]
        Reset-EncodeTelemetryState
        Update-VideoArchiveProgress -Current ($index + 1) -Completed $completedCount -Total $fileCount -CurrentFile $file.RelativePath -StartTime $runStart -ProcessedSourceMb ([math]::Round($processedSourceBytes / 1MB, 2)) -TotalSourceMb ([math]::Round($totalSourceBytes / 1MB, 2)) -Encoded $summary.Encoded -Skipped $summary.Skipped -Failed $summary.Failed -DryRun $summary.DryRun -ResumeSkipped $summary.ResumeSkipped

        $tempOutputFile = $null
        $finalOutputFile = $null
        $metadataSidecarPath = $null
        $outputPromoted = $false

        try {
            $videoInfo = Get-VideoInfo -Path $file.Path -MediaInfoPath $config.Tools.MediaInfo
            $sourceMetadata = Get-VideoMetadataSnapshot -Path $file.Path -ExifToolPath $config.Tools.ExifTool
            $captureDateResult = Resolve-VideoCaptureDate -Path $file.Path -ExifToolPath $config.Tools.ExifTool -DateConfig $config.Dates
            if ($videoInfo.IsHdr) {
                $summary.Hdr++
            } else {
                $summary.Sdr++
            }

            switch ([string]$captureDateResult.Source) {
                'Metadata' { $summary.CaptureDateMetadata++ }
                'FileName' { $summary.CaptureDateFileName++ }
                default { $summary.CaptureDateMissing++ }
            }

            Write-CaptureDateStatus -FileName $file.RelativePath -CaptureDateResult $captureDateResult

            foreach ($captureWarning in @($captureDateResult.Warnings)) {
                Write-VideoArchiveStatus -Message ("Warning: {0} | {1}" -f $file.RelativePath, $captureWarning) -Level Warn
            }

            $sourceExtension = [System.IO.Path]::GetExtension($file.Path).ToLowerInvariant()
            if ($RotationMode -eq 'metadata' -and $sourceExtension -notin @('.mp4', '.mov', '.m4v')) {
                throw "Metadata-only rotation supports MP4, MOV, and M4V sources; got '$sourceExtension' for '$($file.Path)'. Select physical rotation."
            }
            $outputExtension = if ($RotationMode -eq 'metadata') { $sourceExtension } else { Get-ArchiveOutputExtension -SourcePath $file.Path -Container $config.Output.Container }
            $relativeOutputPath = [System.IO.Path]::ChangeExtension($file.RelativePath, $outputExtension)
            $outputRoot = if ($videoInfo.IsHdr) { $outputRoots.HDR } else { $outputRoots.SDR }
            $finalOutputFile = Join-Path -Path $outputRoot -ChildPath $relativeOutputPath
            $expectedSidecarFile = if ($outputExtension -eq '.mkv') { Get-VideoMetadataSidecarPath -VideoPath $finalOutputFile } else { $null }
            $requestedCodec = if ($OutputCodec -eq 'auto') { $null } else { $OutputCodec }
            $resolvedOutputCodec = (Resolve-OutputCodec -VideoInfo $videoInfo -EncoderConfig $config.Encoder -RequestedCodec $requestedCodec).ToUpperInvariant()
            $sourceRotation = if ($null -eq $videoInfo.Rotation) { 0 } else { [int][math]::Round([double]$videoInfo.Rotation) }
            $appliedRotation = (($sourceRotation + $resolvedRotationDegrees) % 360 + 360) % 360

            if (-not $captureDateResult.Success -and [bool]$config.Dates.strictDateMode) {
                $summary.Skipped++
                $reason = 'Capture date could not be determined in strict date mode.'
                Write-DecisionStatus -Message ("[{0}/{1}] {2} -> Skip ({3})" -f ($index + 1), $fileCount, $file.RelativePath, $reason) -Action Skip
                Write-LogRecord -Logger $logger -Record (New-VideoArchiveRecord `
                    -SourcePath $file.Path `
                    -OutputPath $finalOutputFile `
                    -Action 'Skip' `
                    -Reason $reason `
                    -OutputGroup $(if ($videoInfo.IsHdr) { 'HDR' } else { 'SDR' }) `
                    -Codec $videoInfo.Codec `
                    -BitrateMbps $videoInfo.BitrateMbps `
                    -IsHdr $videoInfo.IsHdr `
                    -HdrType $videoInfo.HdrType `
                    -SourceSizeMb $videoInfo.SourceSizeMb `
                    -OutputSizeMb $null `
                    -SavingsPercent $null `
                    -ValidationPassed $false `
                    -ValidationWarnings $null `
                    -ValidationErrors $reason `
                    -Duration $null `
                    -DryRunFlag $false `
                    -HdrTypeSource $videoInfo.HdrType `
                    -HdrTypeOutput $null `
                    -SourceWidth $videoInfo.Width `
                    -SourceHeight $videoInfo.Height `
                    -OutputWidth $null `
                    -OutputHeight $null `
                    -SourceTransfer $videoInfo.Transfer `
                    -OutputTransfer $null `
                    -SourcePrimaries $videoInfo.Primaries `
                    -OutputPrimaries $null `
                    -SourceBitDepth $videoInfo.BitDepth `
                    -OutputBitDepth $null `
                    -CaptureDate $null `
                    -CaptureDateSource $captureDateResult.Source `
                    -CaptureDatePattern $captureDateResult.Pattern `
                    -CaptureDateRecognized $false `
                    -CaptureDateWarnings ($captureDateResult.Warnings -join '; ') `
                    -StrictDateMode ([bool]$config.Dates.strictDateMode) `
                    -DateValidationSuccess $false `
                    -OutputCodec $resolvedOutputCodec `
                    -EncoderBackend $(if ($EncoderBackend -eq 'auto') { 'auto' } else { $EncoderBackend }))
                $completedCount++
                $processedSourceBytes += [long]$file.SizeBytes
                continue
            }

            $decision = Get-EncodeDecision -VideoInfo $videoInfo -SourcePath $file.Path -OutputFile $finalOutputFile -SmartSkip $config.SmartSkip -RequiredSidecarFile $expectedSidecarFile -PresetName $config.PresetName -ApplySavingsToSmallFiles:$config.Savings.ApplyToSmallFiles -TargetCodec $resolvedOutputCodec -Force:$Force -NoSmartSkip:$NoSmartSkip -RotationMode $RotationMode -RotationDegrees $resolvedRotationDegrees
            $job = $null
            $protectOutputFromSavingsDiscard = $null -ne $decision.PSObject.Properties['ProtectOutputFromSavingsDiscard'] -and [bool]$decision.ProtectOutputFromSavingsDiscard
            if ($decision.Action -eq 'Encode' -and -not $DryRun) {
                $tempOutputFile = Get-TempOutputPath -FinalOutputPath $finalOutputFile -RunId $logger.RunId
                $job = New-EncodeJob -InputFile $file.Path -OutputFile $tempOutputFile -VideoInfo $videoInfo -Tools $config.Tools -Preset $config.Preset -EncoderConfig $config.Encoder -AudioConfig $config.Audio -RequestedBackend $EncoderBackend -RequestedCodec $requestedCodec -RotationMode $RotationMode -PhysicalRotation $(if ($RotationMode -eq 'physical') { $appliedRotation } else { 0 })

                if ($config.Savings.ProbeEnabled -and $decision.SmartSkipApplied -and -not $protectOutputFromSavingsDiscard -and
                    -not $videoInfo.IsHdr) {
                    try {
                        $estimate = Get-EncodedSavingsEstimate -Job $job -Tools $config.Tools -TempFolder $config.Output.TempFolder -SampleSeconds $config.Savings.ProbeSampleSeconds -MinDurationSeconds $config.Savings.ProbeMinDurationSeconds -OnStart { Write-VideoArchiveStatus -Message ("Savings probe: {0}" -f $file.RelativePath) }
                        if ($null -ne $estimate) {
                            $forecast = Get-OutputSavings -SourceBytes $file.SizeBytes -OutputBytes $estimate.OutputBytes -Policy $config.Savings
                            $optimistic = Get-OutputSavings -SourceBytes $file.SizeBytes -OutputBytes $estimate.OptimisticBytes -Policy $config.Savings
                            $estimateText = "estimated $($estimate.BitrateMbps) Mbps total, savings $($forecast.Percent)% ($($forecast.SavedMiB) MiB)"
                            Write-LogMessage -Logger $logger -Message "Savings probe | $($file.Path) | $estimateText"
                            if (-not $optimistic.MeetsMinimum) {
                                $decision.Action = 'Skip'
                                $decision.Reason = "Savings probe $estimateText below threshold $($forecast.ThresholdText) even with optimistic estimate"
                            } else {
                                Write-VideoArchiveStatus -Message "Savings probe: $estimateText. Continuing with full encode."
                            }
                        } else {
                            Write-LogMessage -Logger $logger -Message "Savings probe unavailable | $($file.Path) | Proceeding with full encode"
                        }
                    } catch {
                        Write-LogMessage -Logger $logger -Message "Savings probe failed | $($file.Path) | Proceeding with full encode | $_"
                    }
                }
            }
            Write-DecisionStatus -Message ("[{0}/{1}] {2} -> {3} ({4})" -f ($index + 1), $fileCount, $file.RelativePath, $decision.Action, $decision.Reason) -Action $decision.Action

            if ($decision.Action -eq 'Skip') {
                $summary.Skipped++
                Write-LogRecord -Logger $logger -Record (New-VideoArchiveRecord `
                    -SourcePath $file.Path `
                    -OutputPath $finalOutputFile `
                    -Action 'Skip' `
                    -Reason $decision.Reason `
                    -OutputGroup $decision.OutputGroup `
                    -Codec $videoInfo.Codec `
                    -BitrateMbps $videoInfo.BitrateMbps `
                    -IsHdr $videoInfo.IsHdr `
                    -HdrType $videoInfo.HdrType `
                    -SourceSizeMb $videoInfo.SourceSizeMb `
                    -OutputSizeMb $null `
                    -SavingsPercent $null `
                    -ValidationPassed $false `
                    -ValidationWarnings $null `
                    -ValidationErrors $null `
                    -Duration $null `
                    -DryRunFlag $false `
                    -HdrTypeSource $videoInfo.HdrType `
                    -HdrTypeOutput $null `
                    -SourceWidth $videoInfo.Width `
                    -SourceHeight $videoInfo.Height `
                    -OutputWidth $null `
                    -OutputHeight $null `
                    -SourceTransfer $videoInfo.Transfer `
                    -OutputTransfer $null `
                    -SourcePrimaries $videoInfo.Primaries `
                    -OutputPrimaries $null `
                    -SourceBitDepth $videoInfo.BitDepth `
                    -OutputBitDepth $null `
                    -CaptureDate (Get-CaptureDateRecordText -CaptureDateResult $captureDateResult) `
                    -CaptureDateSource $captureDateResult.Source `
                    -CaptureDatePattern $captureDateResult.Pattern `
                    -CaptureDateRecognized $captureDateResult.Success `
                    -CaptureDateWarnings ($captureDateResult.Warnings -join '; ') `
                    -StrictDateMode ([bool]$config.Dates.strictDateMode) `
                    -DateValidationSuccess $captureDateResult.Success `
                    -OutputCodec $resolvedOutputCodec `
                    -EncoderBackend $(if ($EncoderBackend -eq 'auto') { 'auto' } else { $EncoderBackend }))
                $completedCount++
                $processedSourceBytes += [long]$file.SizeBytes
                continue
            }

            if ($DryRun) {
                $summary.DryRun++
                Write-LogRecord -Logger $logger -Record (New-VideoArchiveRecord `
                    -SourcePath $file.Path `
                    -OutputPath $finalOutputFile `
                    -Action 'DryRun' `
                    -Reason $decision.Reason `
                    -OutputGroup $decision.OutputGroup `
                    -Codec $videoInfo.Codec `
                    -BitrateMbps $videoInfo.BitrateMbps `
                    -IsHdr $videoInfo.IsHdr `
                    -HdrType $videoInfo.HdrType `
                    -SourceSizeMb $videoInfo.SourceSizeMb `
                    -OutputSizeMb $null `
                    -SavingsPercent $null `
                    -ValidationPassed $false `
                    -ValidationWarnings $null `
                    -ValidationErrors $null `
                    -Duration $null `
                    -DryRunFlag $true `
                    -HdrTypeSource $videoInfo.HdrType `
                    -HdrTypeOutput $null `
                    -SourceWidth $videoInfo.Width `
                    -SourceHeight $videoInfo.Height `
                    -OutputWidth $null `
                    -OutputHeight $null `
                    -SourceTransfer $videoInfo.Transfer `
                    -OutputTransfer $null `
                    -SourcePrimaries $videoInfo.Primaries `
                    -OutputPrimaries $null `
                    -SourceBitDepth $videoInfo.BitDepth `
                    -OutputBitDepth $null `
                    -CaptureDate (Get-CaptureDateRecordText -CaptureDateResult $captureDateResult) `
                    -CaptureDateSource $captureDateResult.Source `
                    -CaptureDatePattern $captureDateResult.Pattern `
                    -CaptureDateRecognized $captureDateResult.Success `
                    -CaptureDateWarnings ($captureDateResult.Warnings -join '; ') `
                    -StrictDateMode ([bool]$config.Dates.strictDateMode) `
                    -DateValidationSuccess $captureDateResult.Success `
                    -OutputCodec $resolvedOutputCodec `
                    -EncoderBackend $(if ($EncoderBackend -eq 'auto') { 'auto' } else { $EncoderBackend }))
                $completedCount++
                $processedSourceBytes += [long]$file.SizeBytes
                continue
            }

            $encodeResult = Invoke-EncodeJob -Job $job -ProgressCallback { param($telemetry) Update-EncodeTelemetry -Telemetry $telemetry -Completed $completedCount -Total $fileCount -StartTime $runStart -Encoded $summary.Encoded -Skipped $summary.Skipped -Failed $summary.Failed -DryRun $summary.DryRun -ResumeSkipped $summary.ResumeSkipped }
            $tempOutputFile = $encodeResult.OutputFile

            if (-not $encodeResult.Success) {
                $summary.Failed++
                Write-LogRecord -Logger $logger -Record (New-VideoArchiveRecord `
                    -SourcePath $file.Path `
                    -OutputPath $finalOutputFile `
                    -Action 'Failed' `
                    -Reason ("{0} failed with exit code {1}. {2}" -f $job.EncoderLabel, $encodeResult.ExitCode, $encodeResult.Log) `
                    -OutputGroup $decision.OutputGroup `
                    -Codec $videoInfo.Codec `
                    -BitrateMbps $videoInfo.BitrateMbps `
                    -IsHdr $videoInfo.IsHdr `
                    -HdrType $videoInfo.HdrType `
                    -SourceSizeMb $videoInfo.SourceSizeMb `
                    -OutputSizeMb $null `
                    -SavingsPercent $null `
                    -ValidationPassed $false `
                    -ValidationWarnings $null `
                    -ValidationErrors $encodeResult.Log `
                    -Duration $encodeResult.Duration.ToString() `
                    -DryRunFlag $false `
                    -HdrTypeSource $videoInfo.HdrType `
                    -HdrTypeOutput $null `
                    -SourceWidth $videoInfo.Width `
                    -SourceHeight $videoInfo.Height `
                    -OutputWidth $null `
                    -OutputHeight $null `
                    -SourceTransfer $videoInfo.Transfer `
                    -OutputTransfer $null `
                    -SourcePrimaries $videoInfo.Primaries `
                    -OutputPrimaries $null `
                    -SourceBitDepth $videoInfo.BitDepth `
                    -OutputBitDepth $null `
                    -CaptureDate (Get-CaptureDateRecordText -CaptureDateResult $captureDateResult) `
                    -CaptureDateSource $captureDateResult.Source `
                    -CaptureDatePattern $captureDateResult.Pattern `
                    -CaptureDateRecognized $captureDateResult.Success `
                    -CaptureDateWarnings ($captureDateResult.Warnings -join '; ') `
                    -StrictDateMode ([bool]$config.Dates.strictDateMode) `
                    -DateValidationSuccess $false `
                    -OutputCodec $job.Codec.ToUpperInvariant() `
                    -EncoderBackend $job.Backend)
                $completedCount++
                $processedSourceBytes += [long]$file.SizeBytes
                continue
            }

            $finalDirectory = Split-Path -Path $finalOutputFile -Parent
            if (-not (Test-Path -LiteralPath $finalDirectory -PathType Container)) {
                New-Item -ItemType Directory -Path $finalDirectory -Force | Out-Null
            }

            Move-Item -LiteralPath $tempOutputFile -Destination $finalOutputFile -Force
            $outputPromoted = $true
            Copy-VideoMetadata -SourceFile $file.Path -DestinationFile $finalOutputFile -ExifToolPath $config.Tools.ExifTool -PreserveWindowsTimestamps:([bool]$config.Metadata.preserveWindowsTimestamps) -FileTimestampMode ([string]$config.Metadata.fileTimestampMode) -CaptureDate $(if ($captureDateResult.Success) { $captureDateResult.DateTime } else { $null }) -CaptureDateTimeOffset $captureDateResult.DateTimeOffset -HasTimezone:$captureDateResult.HasTimezone -CaptureDateSource ([string]$captureDateResult.Source) -ExcludeRotation:($RotationMode -eq 'physical') | Out-Null
            if ($captureDateResult.Success -and $outputExtension -in @('.mp4', '.mov', '.m4v')) {
                Set-VideoCaptureDate -Path $finalOutputFile -CaptureDate $captureDateResult.DateTime -CaptureDateTimeOffset $captureDateResult.DateTimeOffset -HasTimezone:$captureDateResult.HasTimezone -Source $captureDateResult.Source -ExifToolPath $config.Tools.ExifTool -SetAllCommonDateTags:([bool]$config.Dates.setAllCommonDateTags) | Out-Null
                if ([bool]$config.Metadata.preserveWindowsTimestamps) {
                    Set-FileSystemTimestamps -SourceFile $file.Path -DestinationFile $finalOutputFile -FileTimestampMode ([string]$config.Metadata.fileTimestampMode) -CaptureDate $captureDateResult.DateTime -CaptureDateTimeOffset $captureDateResult.DateTimeOffset -HasTimezone:$captureDateResult.HasTimezone -CaptureDateSource ([string]$captureDateResult.Source)
                }
            }

            if ($RotationMode -in @('metadata', 'physical') -and $outputExtension -in @('.mp4', '.mov', '.m4v')) {
                $targetRotation = if ($RotationMode -eq 'metadata') { $appliedRotation } else { 0 }
                Set-VideoRotationMetadata -Path $finalOutputFile -RotationDegrees $targetRotation -ExifToolPath $config.Tools.ExifTool | Out-Null
                if ([bool]$config.Metadata.preserveWindowsTimestamps) {
                    Set-FileSystemTimestamps -SourceFile $file.Path -DestinationFile $finalOutputFile -FileTimestampMode ([string]$config.Metadata.fileTimestampMode) -CaptureDate $(if ($captureDateResult.Success) { $captureDateResult.DateTime } else { $null }) -CaptureDateTimeOffset $captureDateResult.DateTimeOffset -HasTimezone:$captureDateResult.HasTimezone -CaptureDateSource ([string]$captureDateResult.Source)
                }
            }

            if ($outputExtension -eq '.mkv') {
                $metadataSidecarPath = Write-VideoMetadataSidecar -SourceFile $file.Path -OutputFile $finalOutputFile -CaptureDateResult $captureDateResult -SourceMetadata $sourceMetadata
            }

            $outputInfo = Get-VideoInfo -Path $finalOutputFile -MediaInfoPath $config.Tools.MediaInfo
            $outputMetadata = Get-VideoMetadataSnapshot -Path $finalOutputFile -ExifToolPath $config.Tools.ExifTool
            $validation = Test-EncodedVideo -SourceFile $file.Path -SourceInfo $videoInfo -OutputInfo $outputInfo -OutputFile $finalOutputFile -FfprobePath $config.Tools.Ffprobe -ValidateTimestamps:([bool]$config.Metadata.preserveWindowsTimestamps) -SourceMetadata $sourceMetadata -OutputMetadata $outputMetadata -CaptureDateResult $captureDateResult -StrictDateMode:([bool]$config.Dates.strictDateMode) -FileTimestampMode ([string]$config.Metadata.fileTimestampMode) -ExpectedOutputCodec $job.Codec.ToUpperInvariant() -ExpectedAudioMode $job.AudioMode -SidecarPath $metadataSidecarPath -RotationMode $RotationMode -AppliedRotation $appliedRotation

            if (-not $validation.Success) {
                $summary.Failed++
                Write-VideoArchiveStatus -Message ("Validation failed: {0}" -f ($validation.Errors -join '; ')) -Level Error
                Write-LogRecord -Logger $logger -Record (New-VideoArchiveRecord `
                    -SourcePath $file.Path `
                    -OutputPath $finalOutputFile `
                    -Action 'Failed' `
                    -Reason ($validation.Errors -join '; ') `
                    -OutputGroup $decision.OutputGroup `
                    -Codec $videoInfo.Codec `
                    -BitrateMbps $videoInfo.BitrateMbps `
                    -IsHdr $videoInfo.IsHdr `
                    -HdrType $videoInfo.HdrType `
                    -SourceSizeMb $videoInfo.SourceSizeMb `
                    -OutputSizeMb $null `
                    -SavingsPercent $null `
                    -ValidationPassed $false `
                    -ValidationWarnings ($validation.Warnings -join '; ') `
                    -ValidationErrors ($validation.Errors -join '; ') `
                    -Duration $encodeResult.Duration.ToString() `
                    -DryRunFlag $false `
                    -HdrTypeSource $videoInfo.HdrType `
                    -HdrTypeOutput $outputInfo.HdrType `
                    -SourceWidth $videoInfo.Width `
                    -SourceHeight $videoInfo.Height `
                    -OutputWidth $outputInfo.Width `
                    -OutputHeight $outputInfo.Height `
                    -SourceTransfer $videoInfo.Transfer `
                    -OutputTransfer $outputInfo.Transfer `
                    -SourcePrimaries $videoInfo.Primaries `
                    -OutputPrimaries $outputInfo.Primaries `
                    -SourceBitDepth $videoInfo.BitDepth `
                    -OutputBitDepth $outputInfo.BitDepth `
                    -CaptureDate (Get-CaptureDateRecordText -CaptureDateResult $captureDateResult) `
                    -CaptureDateSource $captureDateResult.Source `
                    -CaptureDatePattern $captureDateResult.Pattern `
                    -CaptureDateRecognized $captureDateResult.Success `
                    -CaptureDateWarnings (($captureDateResult.Warnings + $validation.Warnings) -join '; ') `
                    -StrictDateMode ([bool]$config.Dates.strictDateMode) `
                    -DateValidationSuccess $false `
                    -OutputCodec $job.Codec.ToUpperInvariant() `
                    -EncoderBackend $job.Backend)
                Remove-IfExists -Path $metadataSidecarPath
                Remove-IfExists -Path $finalOutputFile
                $outputPromoted = $false
                $completedCount++
                $processedSourceBytes += [long]$file.SizeBytes
                continue
            }

            $sourceBytes = (Get-Item -LiteralPath $file.Path).Length
            $outputBytes = (Get-Item -LiteralPath $finalOutputFile).Length
            $sourceSizeMb = [math]::Round($sourceBytes / 1MB, 2)
            $outputSizeMb = [math]::Round($outputBytes / 1MB, 2)
            $savings = Get-OutputSavings -SourceBytes $sourceBytes -OutputBytes $outputBytes -Policy $config.Savings
            $savingsPercent = $savings.Percent

            $smartSkipActive = (-not $Force) -and (-not $NoSmartSkip) -and [bool]$config.SmartSkip.enabled
            if ($smartSkipActive -and -not $protectOutputFromSavingsDiscard -and -not $savings.MeetsMinimum) {
                Remove-IfExists -Path $finalOutputFile
                Remove-IfExists -Path $metadataSidecarPath
                $summary.Skipped++
                Write-FileResultStatus -FileName $file.RelativePath -Action 'Discarded' -SourceSizeMb $sourceSizeMb -OutputSizeMb $outputSizeMb -SavingsPercent $savingsPercent -Duration $encodeResult.Duration
                Write-LogRecord -Logger $logger -Record (New-VideoArchiveRecord `
                    -SourcePath $file.Path `
                    -OutputPath $finalOutputFile `
                    -Action 'Skip' `
                    -Reason ("Savings {0}% ({1} MiB) below threshold {2}" -f $savingsPercent, $savings.SavedMiB, $savings.ThresholdText) `
                    -OutputGroup $decision.OutputGroup `
                    -Codec $videoInfo.Codec `
                    -BitrateMbps $videoInfo.BitrateMbps `
                    -IsHdr $videoInfo.IsHdr `
                    -HdrType $videoInfo.HdrType `
                    -SourceSizeMb $sourceSizeMb `
                    -OutputSizeMb $outputSizeMb `
                    -SavingsPercent $savingsPercent `
                    -ValidationPassed $true `
                    -ValidationWarnings ($validation.Warnings -join '; ') `
                    -ValidationErrors $null `
                    -Duration $encodeResult.Duration.ToString() `
                    -DryRunFlag $false `
                    -HdrTypeSource $videoInfo.HdrType `
                    -HdrTypeOutput $outputInfo.HdrType `
                    -SourceWidth $videoInfo.Width `
                    -SourceHeight $videoInfo.Height `
                    -OutputWidth $outputInfo.Width `
                    -OutputHeight $outputInfo.Height `
                    -SourceTransfer $videoInfo.Transfer `
                    -OutputTransfer $outputInfo.Transfer `
                    -SourcePrimaries $videoInfo.Primaries `
                    -OutputPrimaries $outputInfo.Primaries `
                    -SourceBitDepth $videoInfo.BitDepth `
                    -OutputBitDepth $outputInfo.BitDepth `
                    -CaptureDate (Get-CaptureDateRecordText -CaptureDateResult $captureDateResult) `
                    -CaptureDateSource $captureDateResult.Source `
                    -CaptureDatePattern $captureDateResult.Pattern `
                    -CaptureDateRecognized $captureDateResult.Success `
                    -CaptureDateWarnings (($captureDateResult.Warnings + $validation.Warnings) -join '; ') `
                    -StrictDateMode ([bool]$config.Dates.strictDateMode) `
                    -DateValidationSuccess $validation.Success `
                    -OutputCodec $job.Codec.ToUpperInvariant() `
                    -EncoderBackend $job.Backend)
                $completedCount++
                $processedSourceBytes += [long]$file.SizeBytes
                continue
            }

            $summary.Encoded++
            $processedSourceBytes += [long]$file.SizeBytes
            $encodedSourceBytes += $sourceBytes
            $encodedOutputBytes += $outputBytes
            $encodedSavingsSum += $savingsPercent
            Write-FileResultStatus -FileName $file.RelativePath -Action 'Encoded' -SourceSizeMb $sourceSizeMb -OutputSizeMb $outputSizeMb -SavingsPercent $savingsPercent -Duration $encodeResult.Duration
            Write-LogRecord -Logger $logger -Record (New-VideoArchiveRecord `
                -SourcePath $file.Path `
                -OutputPath $finalOutputFile `
                -Action 'Encoded' `
                -Reason $decision.Reason `
                -OutputGroup $decision.OutputGroup `
                -Codec $videoInfo.Codec `
                -BitrateMbps $videoInfo.BitrateMbps `
                -IsHdr $videoInfo.IsHdr `
                -HdrType $videoInfo.HdrType `
                -SourceSizeMb $sourceSizeMb `
                -OutputSizeMb $outputSizeMb `
                -SavingsPercent $savingsPercent `
                -ValidationPassed $true `
                -ValidationWarnings ($validation.Warnings -join '; ') `
                -ValidationErrors $null `
                -Duration $encodeResult.Duration.ToString() `
                -DryRunFlag $false `
                -HdrTypeSource $videoInfo.HdrType `
                -HdrTypeOutput $outputInfo.HdrType `
                -SourceWidth $videoInfo.Width `
                -SourceHeight $videoInfo.Height `
                -OutputWidth $outputInfo.Width `
                -OutputHeight $outputInfo.Height `
                -SourceTransfer $videoInfo.Transfer `
                -OutputTransfer $outputInfo.Transfer `
                -SourcePrimaries $videoInfo.Primaries `
                -OutputPrimaries $outputInfo.Primaries `
                -SourceBitDepth $videoInfo.BitDepth `
                -OutputBitDepth $outputInfo.BitDepth `
                -CaptureDate (Get-CaptureDateRecordText -CaptureDateResult $captureDateResult) `
                -CaptureDateSource $captureDateResult.Source `
                -CaptureDatePattern $captureDateResult.Pattern `
                -CaptureDateRecognized $captureDateResult.Success `
                -CaptureDateWarnings (($captureDateResult.Warnings + $validation.Warnings) -join '; ') `
                -StrictDateMode ([bool]$config.Dates.strictDateMode) `
                -DateValidationSuccess $validation.Success `
                -OutputCodec $job.Codec.ToUpperInvariant() `
                -EncoderBackend $job.Backend)
            $completedCount++
        } catch {
            $summary.Failed++
            $errorMessage = Get-ReadableErrorMessage -ErrorRecord $_
            Write-VideoArchiveStatus -Message ("Error: {0}" -f $errorMessage) -Level Error
            Write-LogRecord -Logger $logger -Record (New-VideoArchiveRecord `
                -SourcePath $file.Path `
                -OutputPath $finalOutputFile `
                -Action 'Failed' `
                -Reason $errorMessage `
                -OutputGroup $null `
                -Codec $null `
                -BitrateMbps $null `
                -IsHdr $false `
                -HdrType $null `
                -SourceSizeMb $null `
                -OutputSizeMb $null `
                -SavingsPercent $null `
                -ValidationPassed $false `
                -ValidationWarnings $null `
                -ValidationErrors $errorMessage `
                -Duration $null `
                -DryRunFlag $false `
                -HdrTypeSource $null `
                -HdrTypeOutput $null `
                -SourceWidth $null `
                -SourceHeight $null `
                -OutputWidth $null `
                -OutputHeight $null `
                -SourceTransfer $null `
                -OutputTransfer $null `
                -SourcePrimaries $null `
                -OutputPrimaries $null `
                -SourceBitDepth $null `
                -OutputBitDepth $null)
            Remove-IfExists -Path $tempOutputFile
            if ($outputPromoted) {
                Remove-IfExists -Path $metadataSidecarPath
                Remove-IfExists -Path $finalOutputFile
            }
            $completedCount++
            $processedSourceBytes += [long]$file.SizeBytes
        }
    }

    $summary.TotalElapsed = (Get-Date) - $runStart
    $summary.TotalSourceMb = [math]::Round($totalSourceBytes / 1MB, 2)
    $summary.TotalOutputMb = [math]::Round($encodedOutputBytes / 1MB, 2)
    if ($encodedSourceBytes -gt 0) {
        $summary.TotalSavingsPercent = [math]::Round((($encodedSourceBytes - $encodedOutputBytes) / $encodedSourceBytes) * 100, 2)
    }
    if ($summary.Encoded -gt 0) {
        $summary.AverageEncodedSavingsPercent = [math]::Round(($encodedSavingsSum / $summary.Encoded), 2)
    }
    if ($summary.TotalElapsed.TotalMinutes -gt 0) {
        $summary.FilesPerMinute = [math]::Round(($completedCount / $summary.TotalElapsed.TotalMinutes), 2)
    }

    Write-LogMessage -Logger $logger -Message ("Run finished. Encoded={0} Skipped={1} ResumeSkipped={2} Failed={3} DryRun={4}" -f $summary.Encoded, $summary.Skipped, $summary.ResumeSkipped, $summary.Failed, $summary.DryRun)
    Show-VideoArchiveSummary -Summary $summary
} finally {
    Complete-VideoArchiveProgress
}
