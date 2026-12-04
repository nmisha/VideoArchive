Import-Module "$PSScriptRoot\..\..\Modules\MediaAnalyzer.psm1" -Force

Describe 'MediaAnalyzer' {
    InModuleScope MediaAnalyzer {
        It 'reads the movie timescale from version 0 and version 1 MP4 movie headers' {
            $headers = @(
                '0000000866726565 000000206d6f6f76 000000186d766864 00000000000000000000000000002710'
                '000000016d6f6f760000000000000030 000000206d766864 010000000000000000000000000000000000000000002710'
            )
            $path = Join-Path $TestDrive 'movie-timescale.mp4'
            foreach ($header in $headers) {
                $bytes = [regex]::Matches($header, '[0-9a-f]{2}') | ForEach-Object { [Convert]::ToByte($_.Value, 16) }
                [IO.File]::WriteAllBytes($path, [byte[]]$bytes)
                Get-IsoMediaMovieTimescale -Path $path | Should Be 10000
            }

            [IO.File]::WriteAllBytes($path, [byte[]]$bytes[0..($bytes.Length - 2)])
            (Get-IsoMediaMovieTimescale -Path $path) | Should BeNullOrEmpty
        }
    }

    It 'detects HDR Vivid with HLG base HDR from MediaInfo JSON sample' {
        $sample = @'
{
  "media": {
    "track": [
      {
        "@type": "General",
        "Duration": "12.345"
      },
      {
        "@type": "Video",
        "Format": "HEVC",
        "Width": "3840",
        "Height": "2160",
        "FrameRate": "59.940",
        "BitDepth": "10",
        "BitRate": "77200000",
        "Rotation": "90.000",
        "transfer_characteristics": "HLG",
        "colour_primaries": "BT.2020",
        "matrix_coefficients": "BT.2020 non-constant",
        "HDR_Format": "HDR Vivid"
      },
      {
        "@type": "Audio",
        "Format": "AAC",
        "Channel(s)": "2",
        "BitRate": "448000"
      }
    ]
  }
}
'@

        $result = ConvertFrom-MediaInfoJson -MediaInfoJson $sample -Path 'D:\Video\VID.mp4' -SourceSizeBytes 104857600

        $result.Codec | Should Be 'HEVC'
        $result.Width | Should Be 3840
        $result.Height | Should Be 2160
        $result.BitDepth | Should Be 10
        $result.BitrateMbps | Should Be 77.2
        $result.Rotation | Should Be 90
        $result.IsHdr | Should Be $true
        $result.HdrType | Should Be 'HDR Vivid'
        $result.ColorRange | Should Be $null
        $result.AudioCodec | Should Be 'AAC'
        $result.AudioChannels | Should Be 2
        $result.AudioTrackCount | Should Be 1
        $result.AudioTracks[0].Codec | Should Be 'AAC'
        $result.AudioTracks[0].Channels | Should Be 2
        $result.AudioTracks[0].BitrateKbps | Should Be 448
        $result.AudioBitrateKbps | Should Be 448
    }

    It 'classifies BT.2020 plus HLG as HLG' {
        $sample = @'
{
  "media": {
    "track": [
      {
        "@type": "Video",
        "Format": "HEVC",
        "Width": "3840",
        "Height": "2160",
        "FrameRate": "59.940",
        "BitDepth": "10",
        "transfer_characteristics": "ARIB STD B67",
        "colour_primaries": "BT.2020",
        "matrix_coefficients": "BT.2020 non-constant"
      }
    ]
  }
}
'@

        $result = ConvertFrom-MediaInfoJson -MediaInfoJson $sample -Path 'D:\Video\HLG.mp4' -SourceSizeBytes 104857600

        $result.IsHdr | Should Be $true
        $result.HdrType | Should Be 'HLG'
    }

    It 'classifies SMPTE ST 2084 as PQ' {
        $sample = @'
{
  "media": {
    "track": [
      {
        "@type": "Video",
        "Format": "HEVC",
        "Width": "3840",
        "Height": "2160",
        "FrameRate": "59.940",
        "BitDepth": "10",
        "transfer_characteristics": "SMPTE ST 2084",
        "colour_primaries": "BT.2020",
        "matrix_coefficients": "BT.2020 non-constant"
      }
    ]
  }
}
'@

        $result = ConvertFrom-MediaInfoJson -MediaInfoJson $sample -Path 'D:\Video\PQ.mp4' -SourceSizeBytes 104857600

        $result.IsHdr | Should Be $true
        $result.HdrType | Should Be 'PQ'
    }

    It 'keeps SDR media classified as SDR' {
        $sample = @'
{
  "media": {
    "track": [
      {
        "@type": "General",
        "Duration": "60000"
      },
      {
        "@type": "Video",
        "Format": "AVC",
        "Width": "1920",
        "Height": "1080",
        "FrameRate": "29.970",
        "BitDepth": "8",
        "BitRate": "8500000",
        "transfer_characteristics": "BT.709",
        "colour_primaries": "BT.709",
        "matrix_coefficients": "BT.709"
      },
      {
        "@type": "Audio",
        "Format": "PCM",
        "Channel(s)": "6"
      }
    ]
  }
}
'@

        $result = ConvertFrom-MediaInfoJson -MediaInfoJson $sample -Path 'D:\Video\SDR.mp4' -SourceSizeBytes 52428800

        $result.Codec | Should Be 'AVC'
        $result.IsHdr | Should Be $false
        $result.HdrType | Should Be 'SDR'
        $result.BitDepth | Should Be 8
        $result.DurationSeconds | Should Be 60
        $result.AudioTracks[0].Codec | Should Be 'PCM'
        $result.AudioTracks[0].Channels | Should Be 6
    }
}
