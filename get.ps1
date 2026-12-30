# Public user installer. Keep this outside the archive whose hash it pins.
& {
    $ErrorActionPreference = 'Stop'
    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
        throw 'ShellWave requires FullLanguage mode.'
    }
    # PowerShell shows an error with this ID as its message alone, once and without a position.
    $stop = { param($Text) throw [Management.Automation.ErrorRecord]::new([InvalidOperationException]::new($Text),'NativeCommandErrorMessage','PermissionDenied',$null) }
    # The installer and the shellwave command run script files. Stop before
    # downloading if Windows would block them. Never change the policy here.
    $policy = try { "$(Get-ExecutionPolicy)" } catch { '' }
    if ($policy -in 'Restricted','AllSigned') {
        $managed = Get-ExecutionPolicy -List | Where-Object {
            "$($_.Scope)" -in 'MachinePolicy','UserPolicy' -and "$($_.ExecutionPolicy)" -ne 'Undefined'
        }
        if ($managed) {
            & $stop "ShellWave CLI was not installed. Your organization's PowerShell policy ($policy) blocks it. Ask your administrator."
        }
        if ($policy -eq 'AllSigned') {
            & $stop 'ShellWave CLI was not installed. This PC only runs signed scripts, and this preview is unsigned. Wait for a signed release.'
        }
        & $stop @'
ShellWave CLI was not installed. PowerShell is set to block scripts on this PC.
To allow local scripts for your Windows account, run this command and answer Y if asked:

    Set-ExecutionPolicy -Scope CurrentUser RemoteSigned

Then run the install command again.
'@
    }
    $url = 'https://github.com/ShellWaveOrg/ShellWave-CLI/releases/download/v0.8.1/ShellWave.CLI-0.8.1-x64.zip'
    $expected = '929D3CCBEFCF0D619326DF3DAACB2CD6225B6B7D92DD5127AD49B293D7524032'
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
        # Make the command available in this shell too. Preserve existing entries,
        # including virtual environments and temporary tools.
        $bin = Join-Path $env:LOCALAPPDATA 'Programs\ShellWaveCLI'
        if (![IO.File]::Exists("$bin\shellwave.cmd")) { throw 'ShellWave CLI launcher missing after installation.' }
        $entries = foreach ($part in ($env:Path -split ';')) { $part.Trim().Trim('"').TrimEnd('\') }
        if ($bin -notin $entries) {
            if ($env:Path) { $env:Path = $env:Path.TrimEnd(';') + ';' + $bin }
            else { $env:Path = $bin }
        }
        'ShellWave CLI 0.8.1 installed. Open a project folder in this terminal and start it:'
        ''
        '    cd C:\path\to\your\project'
        '    shellwave'
        ''
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
