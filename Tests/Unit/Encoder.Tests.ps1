Import-Module "$PSScriptRoot\..\..\Modules\Encoder.psm1" -Force

Describe 'Encoder' {
    BeforeAll {
        $tempRoot = Join-Path $env:TEMP ('VideoArchiveEncoder_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null

        $nvencPath = Join-Path $tempRoot 'nvenc.cmd'
        $qsvPath = Join-Path $tempRoot 'qsv.cmd'
        $ffmpegPath = Join-Path $tempRoot 'ffmpeg.cmd'
        $argumentEchoPath = Join-Path $tempRoot 'argument-echo.cmd'

        @'
@echo --no-i-adapt --no-b-adapt --device --weightp --aud --repeat-headers --colorrange --avsync --timestamp-passthrough -m,--mux-option
'@ | Set-Content -LiteralPath $nvencPath -Encoding ascii

        @'
@echo --device --weightp --aud
'@ | Set-Content -LiteralPath $qsvPath -Encoding ascii

        @'
@echo ffmpeg help
'@ | Set-Content -LiteralPath $ffmpegPath -Encoding ascii

        @'
@echo off
set "input="
set "output="
:loop
if "%~1"=="" goto done
if /i "%~1"=="-i" set "input=%~2"
if /i "%~1"=="-o" set "output=%~2"
shift
goto loop
:done
echo INPUT=%input%
type nul > "%output%"
exit /b 0
'@ | Set-Content -LiteralPath $argumentEchoPath -Encoding ascii

        $tools = [pscustomobject]@{
            NvEnc = $nvencPath
            QsvEnc = $qsvPath
            AmfEnc = $null
            Ffmpeg = $ffmpegPath
        }

        $encoderConfig = [pscustomobject]@{
            defaultBackend = 'auto'
            defaultCodec = 'hevc'
            allowHdrAv1 = $false
            autoBackendOrder = @('nvenc', 'qsv', 'amf', 'software')
            preferredGpu = 1
        }

        $preset = [pscustomobject]@{
            description = 'Test preset'
            qvbrHdr = 18
            qvbrSdr = 20
            nvPreset = 'p5'
            lookahead = 16
            multipass = '2pass-quarter'
            aqStrength = 8
            bFrames = 4
            refFrames = 4
            spatialAQ = $true
            temporalAQ = $true
            adaptiveI = $true
            adaptiveB = $true
            strictGop = $false
        }
    }

    AfterAll {
        if (Test-Path -LiteralPath $tempRoot) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force
        }
    }

    It 'falls back from requested HDR AV1 to HEVC when HDR AV1 is disabled' {
        $videoInfo = [pscustomobject]@{ IsHdr = $true }

        $codec = Resolve-OutputCodec -VideoInfo $videoInfo -EncoderConfig $encoderConfig -RequestedCodec 'av1'

        $codec | Should Be 'hevc'
    }

    It 'auto-selects NVENC for AV1 when available' {
        $backend = Resolve-EncoderBackend -Tools $tools -EncoderConfig $encoderConfig -Codec 'av1'

        $backend | Should Be 'nvenc'
    }

    It 'builds an NVENC AV1 job for SDR when requested' {
        $videoInfo = [pscustomobject]@{
            IsHdr = $false
            Primaries = 'BT.709'
            Transfer = 'BT.709'
            Matrix = 'BT.709'
            DurationSeconds = 120
        }

        $job = New-EncodeJob -InputFile 'D:\in.mp4' -OutputFile 'D:\out.mp4' -VideoInfo $videoInfo -Tools $tools -Preset $preset -EncoderConfig $encoderConfig -RequestedCodec 'av1'

        $job.Backend | Should Be 'nvenc'
        $job.Codec | Should Be 'av1'
        ($job.Arguments -join ' ') | Should Match '--codec av1'
        ($job.Arguments -join ' ') | Should Match '--device 1'
    }

    It 'copies the source color tags for SDR BT.601 jobs' {
        $videoInfo = [pscustomobject]@{
            IsHdr = $false
            Primaries = 'BT.601 PAL'
            Transfer = 'BT.709'
            Matrix = 'BT.601'
            ColorRange = 'Full'
            MovieTimescale = 10000
            DurationSeconds = 120
        }

        $job = New-EncodeJob -InputFile 'D:\in.mp4' -OutputFile 'D:\out.mp4' -VideoInfo $videoInfo -Tools $tools -Preset $preset -EncoderConfig $encoderConfig -RequestedBackend nvenc

        $arguments = $job.Arguments -join ' '
        $arguments | Should Match '--colorprim bt470bg'
        $arguments | Should Match '--colormatrix smpte170m'
        $arguments | Should Match '--transfer bt709'
        $arguments | Should Match '--colorrange full'
        $arguments | Should Match '--avsync vfr --timestamp-passthrough'
        $arguments | Should Match '--mux-option movie_timescale:10000'
        $arguments | Should Match '--output-depth 8'
    }

    It 'uses software fallback when explicitly requested' {
        $videoInfo = [pscustomobject]@{
            IsHdr = $false
            Primaries = 'BT.709'
            Transfer = 'BT.709'
            Matrix = 'BT.709'
            DurationSeconds = 180
            ColorRange = 'pc'
            MovieTimescale = 10000
        }

        $job = New-EncodeJob -InputFile 'D:\in.mp4' -OutputFile 'D:\out.mp4' -VideoInfo $videoInfo -Tools $tools -Preset $preset -EncoderConfig $encoderConfig -RequestedBackend 'software'

        $job.Backend | Should Be 'software'
        $job.Codec | Should Be 'hevc'
        ($job.Arguments -join ' ') | Should Match 'libx265'
        ($job.Arguments -join ' ') | Should Match 'crf=20'
        ($job.Arguments -join ' ') | Should Match '-pix_fmt yuvj420p'
        ($job.Arguments -join ' ') | Should Match '-color_range full'
        ($job.Arguments -join ' ') | Should Match '-movie_timescale 10000'

        $mkvJob = New-EncodeJob -InputFile 'D:\in.mp4' -OutputFile 'D:\out.mkv' -VideoInfo $videoInfo -Tools $tools -Preset $preset -EncoderConfig $encoderConfig -RequestedBackend 'software'
        ($mkvJob.Arguments -join ' ') | Should Not Match '-movie_timescale'
        ($job.Arguments -join ' ') | Should Match '-copyts .* -fps_mode:v passthrough -enc_time_base:v demux'
    }

    It 'adds the Rigaya physical rotation filter' {
        $videoInfo = [pscustomobject]@{ IsHdr = $false; Primaries = 'BT.709'; Transfer = 'BT.709'; Matrix = 'BT.709'; DurationSeconds = 10; AudioTracks = @(); Codec = 'AVC' }

        $job = New-EncodeJob -InputFile 'D:\in.mp4' -OutputFile 'D:\out.mp4' -VideoInfo $videoInfo -Tools $tools -Preset $preset -EncoderConfig $encoderConfig -RequestedBackend nvenc -RotationMode physical -PhysicalRotation 90

        ($job.Arguments -join ' ') | Should Match '--vpp-rotate 90'
        $job.PhysicalRotation | Should Be 90
    }

    It 'adds the FFmpeg physical rotation filter' {
        $videoInfo = [pscustomobject]@{ IsHdr = $false; Primaries = 'BT.709'; Transfer = 'BT.709'; Matrix = 'BT.709'; DurationSeconds = 10; AudioTracks = @(); Codec = 'AVC' }

        $job = New-EncodeJob -InputFile 'D:\in.mp4' -OutputFile 'D:\out.mp4' -VideoInfo $videoInfo -Tools $tools -Preset $preset -EncoderConfig $encoderConfig -RequestedBackend software -RotationMode physical -PhysicalRotation 270

        ($job.Arguments -join ' ') | Should Match '-vf transpose=cclock'
        ($job.Arguments -join ' ') | Should Match '-noautorotate'
    }

    It 'builds a stream-copy job for metadata rotation' {
        $videoInfo = [pscustomobject]@{ IsHdr = $false; DurationSeconds = 10; Codec = 'HEVC' }

        $job = New-EncodeJob -InputFile 'D:\in.mp4' -OutputFile 'D:\out.mp4' -VideoInfo $videoInfo -Tools $tools -Preset $preset -EncoderConfig $encoderConfig -RotationMode metadata

        $job.Operation | Should Be 'copy'
        $job.Backend | Should Be 'metadata'
        $job.AudioMode | Should Be 'copy'
        $job.Codec | Should Be 'hevc'
    }

    It 'selects the configured archive container extension' {
        (Get-ArchiveOutputExtension -SourcePath 'D:\camera\clip.MTS' -Container mp4) | Should Be '.mp4'
        (Get-ArchiveOutputExtension -SourcePath 'D:\camera\clip.MTS' -Container mkv) | Should Be '.mkv'
        (Get-ArchiveOutputExtension -SourcePath 'D:\camera\clip.MOV' -Container source) | Should Be '.mov'
        (Get-ArchiveOutputExtension -SourcePath 'D:\camera\clip.MTS' -Container source) | Should Be '.mkv'
    }

    It 'configures Rigaya to convert only non-AAC audio tracks' {
        $videoInfo = [pscustomobject]@{
            IsHdr = $false; Primaries = 'BT.709'; Transfer = 'BT.709'; Matrix = 'BT.709'; DurationSeconds = 120
            AudioTracks = @([pscustomobject]@{ Codec = 'AC-3'; Channels = 2 })
        }
        $audioConfig = [pscustomobject]@{ mode = 'aac'; aacBitrateKbps = 256 }

        $job = New-EncodeJob -InputFile 'D:\in.mts' -OutputFile 'D:\out.mp4' -VideoInfo $videoInfo -Tools $tools -Preset $preset -EncoderConfig $encoderConfig -AudioConfig $audioConfig -RequestedBackend nvenc
        $arguments = $job.Arguments -join ' '

        $arguments | Should Match '--audio-codec aac'
        $arguments | Should Match '--audio-encode-other-codec-only'
        $arguments | Should Match '--audio-bitrate 256'
        $arguments | Should Not Match '--audio-copy'
    }

    It 'selectively converts non-AAC tracks with FFmpeg' {
        $videoInfo = [pscustomobject]@{
            IsHdr = $false; Primaries = 'BT.709'; Transfer = 'BT.709'; Matrix = 'BT.709'; DurationSeconds = 120
            AudioTracks = @(
                [pscustomobject]@{ Codec = 'AC-3'; Channels = 2 },
                [pscustomobject]@{ Codec = 'AAC'; Channels = 2 }
            )
        }
        $audioConfig = [pscustomobject]@{ mode = 'aac'; aacBitrateKbps = 256 }

        $job = New-EncodeJob -InputFile 'D:\in.mkv' -OutputFile 'D:\out.mkv' -VideoInfo $videoInfo -Tools $tools -Preset $preset -EncoderConfig $encoderConfig -AudioConfig $audioConfig -RequestedBackend software
        $arguments = $job.Arguments -join ' '

        $arguments | Should Match '-c:a:0 aac -b:a:0 256k'
        $arguments | Should Not Match '-c:a:1 aac'
    }

    It 'uses each source audio bitrate with Rigaya when requested' {
        $videoInfo = [pscustomobject]@{
            IsHdr = $false; Primaries = 'BT.709'; Transfer = 'BT.709'; Matrix = 'BT.709'; DurationSeconds = 120
            AudioTracks = @(
                [pscustomobject]@{ Codec = 'AC-3'; Channels = 6; BitrateKbps = 448 },
                [pscustomobject]@{ Codec = 'AAC'; Channels = 2; BitrateKbps = 192 }
            )
        }
        $audioConfig = [pscustomobject]@{ mode = 'aac'; aacBitrateKbps = 'source' }

        $job = New-EncodeJob -InputFile 'D:\in.mts' -OutputFile 'D:\out.mp4' -VideoInfo $videoInfo -Tools $tools -Preset $preset -EncoderConfig $encoderConfig -AudioConfig $audioConfig -RequestedBackend nvenc
        $arguments = $job.Arguments -join ' '

        $arguments | Should Match '--audio-bitrate 1\?448'
        $arguments | Should Not Match '--audio-bitrate 2\?192'
    }

    It 'uses source audio bitrate with FFmpeg and falls back when it is unavailable' {
        $videoInfo = [pscustomobject]@{
            IsHdr = $false; Primaries = 'BT.709'; Transfer = 'BT.709'; Matrix = 'BT.709'; DurationSeconds = 120
            AudioTracks = @(
                [pscustomobject]@{ Codec = 'AC-3'; Channels = 6; BitrateKbps = 448 },
                [pscustomobject]@{ Codec = 'DTS'; Channels = 2; BitrateKbps = $null },
                [pscustomobject]@{ Codec = 'AAC'; Channels = 2; BitrateKbps = 192 }
            )
        }
        $audioConfig = [pscustomobject]@{ mode = 'aac'; aacBitrateKbps = 'source' }

        $job = New-EncodeJob -InputFile 'D:\in.mkv' -OutputFile 'D:\out.mkv' -VideoInfo $videoInfo -Tools $tools -Preset $preset -EncoderConfig $encoderConfig -AudioConfig $audioConfig -RequestedBackend software
        $arguments = $job.Arguments -join ' '

        $arguments | Should Match '-b:a:0 448k'
        $arguments | Should Match '-b:a:1 256k'
        $arguments | Should Not Match '-c:a:2 aac'
    }

    It 'quotes Windows command line paths containing spaces' {
        $encoderModule = Get-Module Encoder
        $commandLine = & $encoderModule {
            ConvertTo-WindowsCommandLine -Arguments @(
                '--avsw',
                '-i',
                'D:\Video archive\City day\00000.MTS',
                '-o',
                'D:\Video archive\Encoded files\00000.mkv'
            )
        }

        $commandLine | Should Be '--avsw -i "D:\Video archive\City day\00000.MTS" -o "D:\Video archive\Encoded files\00000.mkv"'
    }

    It 'passes paths containing spaces as single native process arguments' {
        $outputFile = Join-Path $tempRoot 'Encoded files\result.mkv'
        $inputFile = 'D:\Video archive\City day\00000.MTS'
        $job = [pscustomobject]@{
            InputFile = $inputFile
            OutputFile = $outputFile
            ExecutablePath = $argumentEchoPath
            Arguments = @('-i', $inputFile, '-o', $outputFile)
            Backend = 'test'
            Codec = 'hevc'
            TelemetryFormat = 'rigaya'
            EncoderLabel = 'argument-echo.cmd'
            SourceDurationSeconds = 1
        }

        $result = Invoke-EncodeJob -Job $job

        $result.Success | Should Be $true
        $result.Log | Should Be "INPUT=$inputFile"
        $result.OutputFile | Should Be $outputFile
    }
}
