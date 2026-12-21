# Public user installer. Keep this outside the archive whose hash it pins.
& {
    $ErrorActionPreference = 'Stop'
    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
        throw 'ShellWave requires FullLanguage mode.'
    }
    $url = 'https://github.com/ShellWaveOrg/ShellWave-CLI/releases/download/v0.3.0/ShellWave.CLI-0.3.0-x64.zip'
    $expected = '1C7D2D3F3C82CBB5D6D8479910F2FC76A7BD14AA801296BECF302661B1C05AB6'
    $work = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $work
    try {
        $zip = Join-Path $work 'release.zip'
        $source = Join-Path $work 'release'
        Invoke-WebRequest -Uri $url -UseBasicParsing -OutFile $zip -TimeoutSec 90
        if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $expected) {
            throw 'ShellWave CLI checksum mismatch. Installation stopped.'
        }
        Expand-Archive -LiteralPath $zip -DestinationPath $source
        & "$source\install.ps1" -SourcePath $source -Scope User
        # The v0.3.0 ZIP updates the saved user PATH only. Preserve this shell's
        # existing entries, including virtual environments and temporary tools.
        $bin = Join-Path $env:LOCALAPPDATA 'Programs\ShellWaveCLI'
        if (![IO.File]::Exists("$bin\shellwave.cmd")) { throw 'ShellWave CLI launcher missing after installation.' }
        $entries = foreach ($part in ($env:Path -split ';')) { $part.Trim().Trim('"').TrimEnd('\') }
        if ($bin -notin $entries) {
            if ($env:Path) { $env:Path = $env:Path.TrimEnd(';') + ';' + $bin }
            else { $env:Path = $bin }
        }
        'ShellWave CLI 0.3.0 installed. Run shellwave version or shellwave in this terminal.'
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
