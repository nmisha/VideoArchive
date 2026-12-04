Import-Module "$PSScriptRoot\..\..\Modules\Validator.psm1" -Force
Import-Module "$PSScriptRoot\..\..\Modules\Metadata.psm1" -Force

Describe 'Metadata capture instant comparison' {
    It 'accepts QuickTime UTC and an equivalent local date from real snapshot parsing' {
        $source = ConvertFrom-ExifToolJson -ExifToolJson '[{"MediaCreateDate":"2026:09:20 08:08:13"}]'
        $output = ConvertFrom-ExifToolJson -ExifToolJson '[{"CreationDate":"2026:09:20 11:08:13+03:00","MediaCreateDate":"2026:09:20 08:08:13"}]'
        $errors = & (Get-Module Validator) { param($s, $o) @(Test-MetadataPreserved -SourceMetadata $s -OutputMetadata $o) } $source $output
        @($errors).Count | Should Be 0
    }
    It 'rejects a real three-hour shift despite matching wall clocks' {
        $source = [pscustomobject]@{ DateTaken = '2026-09-20T08:08:13Z'; HasGps = $false }
        $output = [pscustomobject]@{ DateTaken = '2026-09-20T08:08:13+03:00'; HasGps = $false }
        $errors = & (Get-Module Validator) { param($s, $o) @(Test-MetadataPreserved -SourceMetadata $s -OutputMetadata $o) } $source $output
        ($errors -join ' ') | Should Match 'DateTaken mismatch'
    }
}

Describe 'Validator' {
    BeforeAll {
        $tempRoot = Join-Path $env:TEMP ('VideoArchiveValidator_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
    }

    AfterAll {
        if (Test-Path -LiteralPath $tempRoot) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force
        }
    }

    It 'passes for preserved HDR parameters and timestamps' {
        $sourceFile = Join-Path $tempRoot 'source.mp4'
        $outputFile = Join-Path $tempRoot 'output.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceItem = Get-Item -LiteralPath $sourceFile
        $outputItem = Get-Item -LiteralPath $outputFile
        $sourceItem.CreationTime = [datetime]'2026-07-05T12:00:00'
        $sourceItem.LastWriteTime = [datetime]'2026-07-05T12:01:00'
        $sourceItem.LastAccessTime = [datetime]'2026-07-05T12:02:00'
        $outputItem.CreationTime = [datetime]'2026-07-05T12:03:00'
        $outputItem.LastWriteTime = [datetime]'2026-07-05T12:03:00'
        $outputItem.LastAccessTime = [datetime]'2026-07-05T12:03:00'

        $sourceInfo = [pscustomobject]@{
            Width = 3840
            Height = 2160
            Fps = 59.94
            Rotation = 90
            IsHdr = $true
            HdrType = 'HDR Vivid'
            BitDepth = 10
            Transfer = 'HLG'
            Primaries = 'BT.2020'
            Matrix = 'BT.2020 non-constant'
            Codec = 'HEVC'
            AudioTrackCount = 1
            AudioCodec = 'AAC'
            AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $outputInfo = [pscustomobject]@{
            Width = 3840
            Height = 2160
            Fps = 59.94
            Rotation = 90
            IsHdr = $true
            HdrType = 'HLG'
            BitDepth = 10
            Transfer = 'HLG'
            Primaries = 'BT.2020'
            Matrix = 'BT.2020 non-constant'
            Codec = 'HEVC'
            AudioTrackCount = 1
            AudioCodec = 'AAC'
            AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $sourceMetadata = [pscustomobject]@{
            DateTaken = '2026-07-05T12:03:00'
            GpsLatitude = 55.7558
            GpsLongitude = 37.6176
            HasGps = $true
        }

        $outputMetadata = [pscustomobject]@{
            DateTaken = '2026-07-05T12:03:00'
            QuickTimeMediaCreateDate = '2026-07-05T12:03:01'
            QuickTimeCreateDate = '2026-07-05T12:03:01'
            GpsLatitude = 55.7558
            GpsLongitude = 37.6176
            HasGps = $true
        }

        $captureDateResult = [pscustomobject]@{
            Success = $true
            DateTime = [datetime]'2026-07-05T12:03:00'
            Source = 'Metadata'
            Pattern = 'QuickTime:MediaCreateDate'
            Warnings = @()
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile -ValidateTimestamps -SourceMetadata $sourceMetadata -OutputMetadata $outputMetadata -CaptureDateResult $captureDateResult -FileTimestampMode captureDate -FileTimestampOffset '+03:00'

        $result.Success | Should Be $true
        $result.Errors.Count | Should Be 0
        ($result.Warnings -join ' | ') | Should Match 'HDR Vivid metadata were not preserved'
    }

    It 'does not apply timezone offset to filename-derived capture date' {
        $sourceFile = Join-Path $tempRoot 'source_filename.mp4'
        $outputFile = Join-Path $tempRoot 'output_filename.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $outputItem = Get-Item -LiteralPath $outputFile
        $outputItem.CreationTime = [datetime]'2026-07-05T12:32:55'
        $outputItem.LastWriteTime = [datetime]'2026-07-05T12:32:55'
        $outputItem.LastAccessTime = [datetime]'2026-07-05T12:32:55'

        $sourceInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 30; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8
            Transfer = 'BT.709'; Primaries = 'BT.709'; Matrix = 'BT.709'; Codec = 'HEVC'; AudioTrackCount = 1
            AudioCodec = 'AAC'; AudioChannels = 2; AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }
        $outputInfo = $sourceInfo
        $outputMetadata = [pscustomobject]@{
            DateTaken = '2026-07-05T12:32:55'
            QuickTimeMediaCreateDate = '2026-07-05T12:32:55'
            QuickTimeCreateDate = '2026-07-05T12:32:55'
            HasGps = $false
        }
        $captureDateResult = [pscustomobject]@{
            Success = $true
            DateTime = [datetime]'2026-07-05T12:32:55'
            Source = 'FileName'
            Pattern = 'VID_yyyyMMdd_HHmmss'
            Warnings = @()
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile -ValidateTimestamps -OutputMetadata $outputMetadata -CaptureDateResult $captureDateResult -FileTimestampMode captureDate -FileTimestampOffset '+03:00'

        $result.Success | Should Be $true
        $result.Errors.Count | Should Be 0
    }

    It 'passes when LastAccessTime differs within tolerance' {
        $sourceFile = Join-Path $tempRoot 'source_tolerant.mp4'
        $outputFile = Join-Path $tempRoot 'output_tolerant.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceItem = Get-Item -LiteralPath $sourceFile
        $outputItem = Get-Item -LiteralPath $outputFile
        $sourceItem.CreationTime = [datetime]'2026-07-05T12:00:00'
        $sourceItem.LastWriteTime = [datetime]'2026-07-05T12:01:00'
        $sourceItem.LastAccessTime = [datetime]'2026-07-05T12:02:00'
        $outputItem.CreationTime = $sourceItem.CreationTime
        $outputItem.LastWriteTime = $sourceItem.LastWriteTime
        $outputItem.LastAccessTime = $sourceItem.LastAccessTime.AddSeconds(1)

        $timestampValidation = Test-FileTimestampsPreserved -SourceFile $sourceFile -OutputFile $outputFile

        $timestampValidation.Errors.Count | Should Be 0
        $timestampValidation.Warnings.Count | Should Be 0
    }

    It 'passes when CreationTime and LastWriteTime differ within tolerance' {
        $sourceFile = Join-Path $tempRoot 'source_time_tolerant.mp4'
        $outputFile = Join-Path $tempRoot 'output_time_tolerant.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceItem = Get-Item -LiteralPath $sourceFile
        $outputItem = Get-Item -LiteralPath $outputFile
        $sourceItem.CreationTime = [datetime]'2026-07-05T12:00:00'
        $sourceItem.LastWriteTime = [datetime]'2026-07-05T12:01:00'
        $sourceItem.LastAccessTime = [datetime]'2026-07-05T12:02:00'
        $outputItem.CreationTime = $sourceItem.CreationTime.AddSeconds(1)
        $outputItem.LastWriteTime = $sourceItem.LastWriteTime.AddSeconds(1)
        $outputItem.LastAccessTime = $sourceItem.LastAccessTime

        $timestampValidation = Test-FileTimestampsPreserved -SourceFile $sourceFile -OutputFile $outputFile

        $timestampValidation.Errors.Count | Should Be 0
        $timestampValidation.Warnings.Count | Should Be 0
    }

    It 'passes when FPS delta is within tolerance' {
        $sourceFile = Join-Path $tempRoot 'source_fps_ok.mp4'
        $outputFile = Join-Path $tempRoot 'output_fps_ok.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceInfo = [pscustomobject]@{
            Width = 3840
            Height = 2160
            Fps = 59.785
            Rotation = 0
            IsHdr = $true
            HdrType = 'HLG'
            BitDepth = 10
            Transfer = 'HLG'
            Primaries = 'BT.2020'
            Matrix = 'BT.2020 non-constant'
            Codec = 'HEVC'
            AudioTrackCount = 1
            AudioCodec = 'AAC'
            AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $outputInfo = [pscustomobject]@{
            Width = 3840
            Height = 2160
            Fps = 59.796
            Rotation = 0
            IsHdr = $true
            HdrType = 'HLG'
            BitDepth = 10
            Transfer = 'HLG'
            Primaries = 'BT.2020'
            Matrix = 'BT.2020 non-constant'
            Codec = 'HEVC'
            AudioTrackCount = 1
            AudioCodec = 'AAC'
            AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile

        $result.Success | Should Be $true
    }

    It 'passes with warnings when SDR BT.709 output tags are missing' {
        $sourceFile = Join-Path $tempRoot 'source_sdr_tags_missing.mp4'
        $outputFile = Join-Path $tempRoot 'output_sdr_tags_missing.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceInfo = [pscustomobject]@{
            Width = 3840
            Height = 2160
            Fps = 30
            Rotation = 0
            IsHdr = $false
            HdrType = 'SDR'
            BitDepth = 8
            Transfer = 'BT.709'
            Primaries = 'BT.709'
            Matrix = 'BT.709'
            Codec = 'AVC'
            AudioTrackCount = 1
            AudioCodec = 'AAC'
            AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $outputInfo = [pscustomobject]@{
            Width = 3840
            Height = 2160
            Fps = 30
            Rotation = 0
            IsHdr = $false
            HdrType = 'SDR'
            BitDepth = 8
            Transfer = ''
            Primaries = ''
            Matrix = ''
            Codec = 'HEVC'
            AudioTrackCount = 1
            AudioCodec = 'AAC'
            AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile

        $result.Success | Should Be $true
        ($result.Warnings -join ' | ') | Should Match 'assumed'
    }

    It 'fails when HDR metadata or timestamps are not preserved' {
        $sourceFile = Join-Path $tempRoot 'source_bad.mp4'
        $outputFile = Join-Path $tempRoot 'output_bad.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceItem = Get-Item -LiteralPath $sourceFile
        $outputItem = Get-Item -LiteralPath $outputFile
        $sourceItem.CreationTime = [datetime]'2026-07-05T12:00:00'
        $sourceItem.LastWriteTime = [datetime]'2026-07-05T12:01:00'
        $sourceItem.LastAccessTime = [datetime]'2026-07-05T12:02:00'
        $outputItem.CreationTime = [datetime]'2026-07-06T12:00:00'
        $outputItem.LastWriteTime = [datetime]'2026-07-06T12:01:00'
        $outputItem.LastAccessTime = [datetime]'2026-07-06T12:02:00'

        $sourceInfo = [pscustomobject]@{
            Width = 3840
            Height = 2160
            Fps = 59.94
            Rotation = 90
            IsHdr = $true
            HdrType = 'HLG'
            BitDepth = 10
            Transfer = 'HLG'
            Primaries = 'BT.2020'
            Matrix = 'BT.2020 non-constant'
            Codec = 'HEVC'
            AudioTrackCount = 1
            AudioCodec = 'AAC'
            AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $outputInfo = [pscustomobject]@{
            Width = 3840
            Height = 2160
            Fps = 59.94
            Rotation = 0
            IsHdr = $false
            HdrType = 'SDR'
            BitDepth = 10
            Transfer = 'BT.709'
            Primaries = 'BT.709'
            Matrix = 'BT.709'
            Codec = 'HEVC'
            AudioTrackCount = 1
            AudioCodec = 'PCM'
            AudioChannels = 1
            AudioTracks = @([pscustomobject]@{ Codec = 'PCM'; Channels = 1 })
        }

        $sourceMetadata = [pscustomobject]@{
            DateTaken = '2026-07-05T12:03:00'
            GpsLatitude = 55.7558
            GpsLongitude = 37.6176
            HasGps = $true
        }

        $outputMetadata = [pscustomobject]@{
            DateTaken = '2026-07-06T12:03:00'
            GpsLatitude = $null
            GpsLongitude = $null
            HasGps = $false
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile -ValidateTimestamps -SourceMetadata $sourceMetadata -OutputMetadata $outputMetadata

        $result.Success | Should Be $false
        ($result.Errors -join ' | ') | Should Match 'HDR source became SDR'
        ($result.Errors -join ' | ') | Should Match 'CreationTime mismatch'
        ($result.Errors -join ' | ') | Should Match 'Rotation mismatch'
        ($result.Errors -join ' | ') | Should Match 'Audio codec mismatch'
        ($result.Errors -join ' | ') | Should Match 'Audio channels mismatch'
        ($result.Errors -join ' | ') | Should Match 'GPS metadata missing in output'
        ($result.Errors -join ' | ') | Should Match 'DateTaken mismatch'
    }

    It 'warns when LastAccessTime exceeds tolerance' {
        $sourceFile = Join-Path $tempRoot 'source_access_bad.mp4'
        $outputFile = Join-Path $tempRoot 'output_access_bad.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceItem = Get-Item -LiteralPath $sourceFile
        $outputItem = Get-Item -LiteralPath $outputFile
        $sourceItem.LastAccessTime = [datetime]'2026-07-05T12:02:00'
        $outputItem.LastAccessTime = $sourceItem.LastAccessTime.AddSeconds(5)

        $timestampValidation = Test-FileTimestampsPreserved -SourceFile $sourceFile -OutputFile $outputFile

        $timestampValidation.Errors.Count | Should Be 0
        ($timestampValidation.Warnings -join ' | ') | Should Match 'LastAccessTime mismatch'
    }

    It 'fails when CreationTime exceeds tolerance' {
        $sourceFile = Join-Path $tempRoot 'source_creation_bad.mp4'
        $outputFile = Join-Path $tempRoot 'output_creation_bad.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceItem = Get-Item -LiteralPath $sourceFile
        $outputItem = Get-Item -LiteralPath $outputFile
        $sourceItem.CreationTime = [datetime]'2026-07-05T12:00:00'
        $sourceItem.LastWriteTime = [datetime]'2026-07-05T12:01:00'
        $sourceItem.LastAccessTime = [datetime]'2026-07-05T12:02:00'
        $outputItem.CreationTime = $sourceItem.CreationTime.AddSeconds(5)
        $outputItem.LastWriteTime = $sourceItem.LastWriteTime
        $outputItem.LastAccessTime = $sourceItem.LastAccessTime

        $timestampValidation = Test-FileTimestampsPreserved -SourceFile $sourceFile -OutputFile $outputFile

        ($timestampValidation.Errors -join ' | ') | Should Match 'CreationTime mismatch'
        $timestampValidation.Warnings.Count | Should Be 0
    }

    It 'fails when FPS delta exceeds tolerance' {
        $sourceFile = Join-Path $tempRoot 'source_fps_bad.mp4'
        $outputFile = Join-Path $tempRoot 'output_fps_bad.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceInfo = [pscustomobject]@{
            Width = 3840
            Height = 2160
            Fps = 59.94
            Rotation = 0
            IsHdr = $true
            HdrType = 'HLG'
            BitDepth = 10
            Transfer = 'HLG'
            Primaries = 'BT.2020'
            Matrix = 'BT.2020 non-constant'
            Codec = 'HEVC'
            AudioTrackCount = 1
            AudioCodec = 'AAC'
            AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $outputInfo = [pscustomobject]@{
            Width = 3840
            Height = 2160
            Fps = 58.94
            Rotation = 0
            IsHdr = $true
            HdrType = 'HLG'
            BitDepth = 10
            Transfer = 'HLG'
            Primaries = 'BT.2020'
            Matrix = 'BT.2020 non-constant'
            Codec = 'HEVC'
            AudioTrackCount = 1
            AudioCodec = 'AAC'
            AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile

        $result.Success | Should Be $false
        ($result.Errors -join ' | ') | Should Match 'FPS mismatch'
    }

    It 'fails when resolution differs' {
        $sourceFile = Join-Path $tempRoot 'source_resolution_bad.mp4'
        $outputFile = Join-Path $tempRoot 'output_resolution_bad.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceInfo = [pscustomobject]@{
            Width = 3840
            Height = 2160
            Fps = 59.94
            Rotation = 0
            IsHdr = $false
            HdrType = 'SDR'
            BitDepth = 8
            Transfer = 'BT.709'
            Primaries = 'BT.709'
            Matrix = 'BT.709'
            Codec = 'HEVC'
            AudioTrackCount = 1
            AudioCodec = 'AAC'
            AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $outputInfo = [pscustomobject]@{
            Width = 1920
            Height = 1080
            Fps = 59.94
            Rotation = 0
            IsHdr = $false
            HdrType = 'SDR'
            BitDepth = 8
            Transfer = 'BT.709'
            Primaries = 'BT.709'
            Matrix = 'BT.709'
            Codec = 'HEVC'
            AudioTrackCount = 1
            AudioCodec = 'AAC'
            AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile

        $result.Success | Should Be $false
        ($result.Errors -join ' | ') | Should Match 'Resolution mismatch'
    }

    It 'warns when capture date is missing in non-strict mode' {
        $sourceFile = Join-Path $tempRoot 'source_date_warn.mp4'
        $outputFile = Join-Path $tempRoot 'output_date_warn.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 30; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8
            Transfer = 'BT.709'; Primaries = 'BT.709'; Matrix = 'BT.709'; Codec = 'HEVC'; AudioTrackCount = 1
            AudioCodec = 'AAC'; AudioChannels = 2; AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }
        $outputInfo = $sourceInfo
        $captureDateResult = [pscustomobject]@{
            Success = $false
            DateTime = $null
            Source = 'None'
            Pattern = $null
            Warnings = @('Capture date could not be determined.', 'Capture date was left empty.')
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile -CaptureDateResult $captureDateResult

        $result.Success | Should Be $true
        ($result.Warnings -join ' | ') | Should Match 'Capture date could not be determined'
    }

    It 'fails when capture date is missing in strict mode' {
        $sourceFile = Join-Path $tempRoot 'source_date_strict.mp4'
        $outputFile = Join-Path $tempRoot 'output_date_strict.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 30; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8
            Transfer = 'BT.709'; Primaries = 'BT.709'; Matrix = 'BT.709'; Codec = 'HEVC'; AudioTrackCount = 1
            AudioCodec = 'AAC'; AudioChannels = 2; AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }
        $outputInfo = $sourceInfo
        $captureDateResult = [pscustomobject]@{
            Success = $false
            DateTime = $null
            Source = 'None'
            Pattern = $null
            Warnings = @('Capture date could not be determined.')
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile -CaptureDateResult $captureDateResult -StrictDateMode $true

        $result.Success | Should Be $false
        ($result.Errors -join ' | ') | Should Match 'strict date mode'
    }

    It 'rejects changed or missing output range when the source range is known' {
        $sourceFile = Join-Path $tempRoot 'range-source.mp4'
        $outputFile = Join-Path $tempRoot 'range-output.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8
        $sourceInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 25; Rotation = 0; IsHdr = $false; HdrType = 'SDR'
            BitDepth = 8; Transfer = $null; Primaries = $null; Matrix = $null; Codec = 'AVC'
            ColorRange = 'Full'; AudioTrackCount = 0; AudioCodec = $null; AudioTracks = @()
        }
        $outputInfo = $sourceInfo.PSObject.Copy()
        $outputInfo.Codec = 'HEVC'

        foreach ($range in @('tv', $null)) {
            $outputInfo.ColorRange = $range
            $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile
            $result.Success | Should Be $false
            ($result.Errors -join ' | ') | Should Match 'Color range mismatch'
        }

        $outputInfo.ColorRange = 'pc'
        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile
        $result.Success | Should Be $true
    }

    It 'rejects shortened audio even with unchanged video timing' {
        $sourceFile = Join-Path $tempRoot 'timing-source.mp4'
        $outputFile = Join-Path $tempRoot 'timing-output.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8
        $sourceInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 60; Rotation = 0; IsHdr = $false; HdrType = 'SDR'
            BitDepth = 8; Transfer = $null; Primaries = $null; Matrix = $null; Codec = 'HEVC'
            AudioTrackCount = 1; AudioCodec = 'AAC'; AudioChannels = 2
            AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        Mock Invoke-VideoArchiveJsonTool -ModuleName Validator {
            if ($Arguments[-1] -like '*timing-source.mp4') {
                '{"streams":[{"codec_type":"video","start_time":"0.2058","duration":"17.188544","nb_frames":"1032"},{"codec_type":"audio","codec_name":"aac","start_time":"0.000000","duration":"17.365333"}]}'
            } else {
                '{"streams":[{"codec_type":"video","start_time":"0.000000","duration":"17.188544","nb_frames":"1032"},{"codec_type":"audio","codec_name":"aac","start_time":"0.007000","duration":"17.152000"}]}'
            }
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $sourceInfo -OutputFile $outputFile -FfprobePath $sourceFile
        $result.Success | Should Be $false
        ($result.Errors -join ' | ') | Should Match 'Audio track 1 duration changed'
        ($result.Errors -join ' | ') | Should Match 'Audio track 1 offset changed'
    }

    It 'accepts swapped dimensions and cleared metadata after physical rotation' {
        $sourceFile = Join-Path $tempRoot 'physical-source.mp4'
        $outputFile = Join-Path $tempRoot 'physical-output.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8
        $sourceInfo = [pscustomobject]@{ Width = 1920; Height = 1080; Fps = 25; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8; Transfer = $null; Primaries = $null; Matrix = $null; Codec = 'AVC'; AudioTrackCount = 0; AudioCodec = $null; AudioTracks = @() }
        $outputInfo = [pscustomobject]@{ Width = 1080; Height = 1920; Fps = 25; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8; Transfer = $null; Primaries = $null; Matrix = $null; Codec = 'HEVC'; AudioTrackCount = 0; AudioCodec = $null; AudioTracks = @() }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile -RotationMode physical -AppliedRotation 90

        $result.Success | Should Be $true
    }

    It 'accepts unchanged dimensions and a composed metadata rotation' {
        $sourceFile = Join-Path $tempRoot 'metadata-source.mp4'
        $outputFile = Join-Path $tempRoot 'metadata-output.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8
        $sourceInfo = [pscustomobject]@{ Width = 1920; Height = 1080; Fps = 25; Rotation = 90; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8; Transfer = $null; Primaries = $null; Matrix = $null; Codec = 'HEVC'; AudioTrackCount = 0; AudioCodec = $null; AudioTracks = @() }
        $outputInfo = [pscustomobject]@{ Width = 1920; Height = 1080; Fps = 25; Rotation = 180; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8; Transfer = $null; Primaries = $null; Matrix = $null; Codec = 'HEVC'; AudioTrackCount = 0; AudioCodec = $null; AudioTracks = @() }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile -RotationMode metadata -AppliedRotation 180

        $result.Success | Should Be $true
    }

    It 'treats missing rotation and zero rotation as equivalent' {
        $sourceFile = Join-Path $tempRoot 'source_rotation_default.mp4'
        $outputFile = Join-Path $tempRoot 'output_rotation_zero.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 25; Rotation = $null; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8
            Transfer = 'BT.709'; Primaries = 'BT.709'; Matrix = 'BT.709'; Codec = 'AVC'; AudioTrackCount = 1
            AudioCodec = 'AC-3'; AudioChannels = 2; AudioTracks = @([pscustomobject]@{ Codec = 'AC-3'; Channels = 2 })
        }
        $outputInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 25; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8
            Transfer = 'BT.709'; Primaries = 'BT.709'; Matrix = 'BT.709'; Codec = 'HEVC'; AudioTrackCount = 1
            AudioCodec = 'AC-3'; AudioChannels = 2; AudioTracks = @([pscustomobject]@{ Codec = 'AC-3'; Channels = 2 })
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile

        $result.Success | Should Be $true
    }

    It 'validates capture date when only one output date tag exists' {
        $captureDateResult = [pscustomobject]@{
            Success = $true
            DateTime = [datetime]'2012-09-01T22:08:13'
            Source = 'Metadata'
            Pattern = 'DateTimeOriginal'
            Warnings = @()
        }
        $outputMetadata = [pscustomobject]@{
            QuickTimeMediaCreateDate = '2012-09-01T22:08:13'
            QuickTimeCreateDate = $null
        }
        $validatorModule = Get-Module Validator

        $result = & $validatorModule {
            param($CaptureDateResult, $OutputMetadata)
            Test-CaptureDateValidation `
                -CaptureDateResult $CaptureDateResult `
                -OutputMetadata $OutputMetadata `
                -StrictDateMode $false
        } $captureDateResult $outputMetadata

        @($result.Errors).Count | Should Be 0
    }

    It 'warns instead of failing when MKV capture date is preserved in a sidecar' {
        $sourceFile = Join-Path $tempRoot 'source_mkv_date.mts'
        $outputFile = Join-Path $tempRoot 'output_mkv_date.mkv'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $expectedFileDate = [datetime]'2012-09-01T22:08:13'
        $outputItem = Get-Item -LiteralPath $outputFile
        $outputItem.CreationTime = $expectedFileDate
        $outputItem.LastWriteTime = $expectedFileDate
        $outputItem.LastAccessTime = $expectedFileDate

        $sourceInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 25; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8
            Transfer = 'BT.709'; Primaries = 'BT.709'; Matrix = 'BT.709'; Codec = 'AVC'; AudioTrackCount = 1
            AudioCodec = 'AC-3'; AudioChannels = 2; AudioTracks = @([pscustomobject]@{ Codec = 'AC-3'; Channels = 2 })
        }
        $outputInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 25; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8
            Transfer = 'BT.709'; Primaries = 'BT.709'; Matrix = 'BT.709'; Codec = 'HEVC'; AudioTrackCount = 1
            AudioCodec = 'AC-3'; AudioChannels = 2; AudioTracks = @([pscustomobject]@{ Codec = 'AC-3'; Channels = 2 })
        }
        $sourceMetadata = [pscustomobject]@{ DateTaken = '2012-09-01T22:08:13'; HasGps = $false }
        $outputMetadata = [pscustomobject]@{
            DateTaken = $null; HasGps = $false
            QuickTimeMediaCreateDate = $null; QuickTimeCreateDate = $null
        }
        $captureDateResult = [pscustomobject]@{
            Success = $true; DateTime = [datetime]'2012-09-01T22:08:13'; Source = 'Metadata'; Pattern = 'DateTimeOriginal'; Warnings = @()
        }
        $sidecarPath = [System.IO.Path]::ChangeExtension($outputFile, '.metadata.json')
        [pscustomobject]@{
            SchemaVersion = 1
            SourceFile = [System.IO.Path]::GetFullPath($sourceFile)
            OutputFile = [System.IO.Path]::GetFullPath($outputFile)
            CaptureDate = '2012-09-01T22:08:13'
            CaptureDateSource = 'Metadata'
            CaptureDatePattern = 'DateTimeOriginal'
            GpsLatitude = $null
            GpsLongitude = $null
            SourceFileSizeBytes = (Get-Item -LiteralPath $sourceFile).Length
            SourceLastWriteTimeUtc = (Get-Item -LiteralPath $sourceFile).LastWriteTimeUtc.ToString('o')
        } | ConvertTo-Json | Set-Content -LiteralPath $sidecarPath -Encoding UTF8

        $result = Test-EncodedVideo `
            -SourceFile $sourceFile `
            -SourceInfo $sourceInfo `
            -OutputInfo $outputInfo `
            -OutputFile $outputFile `
            -ValidateTimestamps `
            -SourceMetadata $sourceMetadata `
            -OutputMetadata $outputMetadata `
            -CaptureDateResult $captureDateResult `
            -FileTimestampMode captureDate `
            -FileTimestampOffset '+03:00' `
            -SidecarPath $sidecarPath

        $result.Success | Should Be $true
        ($result.Warnings -join ' | ') | Should Match 'metadata sidecar'
    }

    It 'accepts AV1 when AV1 is the expected output codec' {
        $sourceFile = Join-Path $tempRoot 'source_av1_ok.mp4'
        $outputFile = Join-Path $tempRoot 'output_av1_ok.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8

        $sourceInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 30; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8
            Transfer = 'BT.709'; Primaries = 'BT.709'; Matrix = 'BT.709'; Codec = 'AVC'; AudioTrackCount = 1
            AudioCodec = 'AAC'; AudioChannels = 2; AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }
        $outputInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 30; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8
            Transfer = 'BT.709'; Primaries = 'BT.709'; Matrix = 'BT.709'; Codec = 'AV1'; AudioTrackCount = 1
            AudioCodec = 'AAC'; AudioChannels = 2; AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile -ExpectedOutputCodec AV1

        $result.Success | Should Be $true
    }

    It 'accepts AAC output for a non-AAC source when AAC conversion is enabled' {
        $sourceFile = Join-Path $tempRoot 'source_audio_ac3.mp4'
        $outputFile = Join-Path $tempRoot 'output_audio_aac.mp4'
        Set-Content -LiteralPath $sourceFile -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $outputFile -Value 'output' -Encoding utf8
        $sourceInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 25; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8
            Transfer = 'BT.709'; Primaries = 'BT.709'; Matrix = 'BT.709'; Codec = 'AVC'; AudioTrackCount = 1
            AudioCodec = 'AC-3'; AudioChannels = 2; AudioTracks = @([pscustomobject]@{ Codec = 'AC-3'; Channels = 2 })
        }
        $outputInfo = [pscustomobject]@{
            Width = 1920; Height = 1080; Fps = 25; Rotation = 0; IsHdr = $false; HdrType = 'SDR'; BitDepth = 8
            Transfer = 'BT.709'; Primaries = 'BT.709'; Matrix = 'BT.709'; Codec = 'HEVC'; AudioTrackCount = 1
            AudioCodec = 'AAC'; AudioChannels = 2; AudioTracks = @([pscustomobject]@{ Codec = 'AAC'; Channels = 2 })
        }

        $result = Test-EncodedVideo -SourceFile $sourceFile -SourceInfo $sourceInfo -OutputInfo $outputInfo -OutputFile $outputFile -ExpectedAudioMode aac

        $result.Success | Should Be $true
    }

    It 'validates both UTC QuickTime time and the original offset' {
        $captureDate = [datetimeoffset]::Parse('2012-09-01T22:08:13+04:00')
        $captureDateResult = [pscustomobject]@{
            Success = $true; DateTime = $captureDate.DateTime; DateTimeOffset = $captureDate; HasTimezone = $true
            Source = 'Metadata'; Pattern = 'DateTimeOriginal'; Warnings = @()
        }
        $outputMetadata = [pscustomobject]@{
            QuickTimeMediaCreateDate = '2012-09-01T18:08:13'
            QuickTimeCreateDate = '2012-09-01T18:08:13'
            KeysCreationDate = '2012-09-01T22:08:13+04:00'
            XmpCreateDate = '2012-09-01T22:08:13+04:00'
        }

        $result = & (Get-Module Validator) { param($capture, $metadata) Test-CaptureDateValidation -CaptureDateResult $capture -OutputMetadata $metadata } $captureDateResult $outputMetadata

        @($result.Errors).Count | Should Be 0
    }
}
