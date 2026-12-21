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
        'ShellWave CLI 0.3.0 installed. Open a new terminal and run shellwave version.'
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
