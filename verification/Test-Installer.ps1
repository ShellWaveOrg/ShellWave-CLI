# Install, repair, upgrade and remove the Windows installer for real. Disposable machines only:
# this changes the current account's PATH and installed apps.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Archive,
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][string]$PreviousInstaller,
    [string]$PowerShell7,
    [string]$LogDirectory = (Join-Path ([IO.Path]::GetTempPath()) 'shellwave-installer-test'),
    [switch]$StandardUser,
    [string]$PublishedInstaller
)

$ErrorActionPreference = 'Stop'
if ($env:USERNAME -ne 'WDAGUtilityAccount' -and $env:GITHUB_ACTIONS -ne 'true') {
    throw 'Run this only in Windows Sandbox or a hosted CI runner.'
}
$folder = Join-Path $env:LOCALAPPDATA 'Programs\ShellWaveCLI'
$family = '{FECF6598-EC58-4B0B-8E9A-506F81808361}'
if ((Test-Path -LiteralPath $folder) -or (Test-Path 'HKCU:\Software\ShellWave\CLI')) { throw 'ShellWave CLI is already on this machine.' }
$null = New-Item -ItemType Directory -Path $LogDirectory -Force
$work = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
$failures = [Collections.Generic.List[string]]::new()
$legacy = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

function Assert-That {
    param([string]$Name, [bool]$Condition, [string]$Detail)
    if ($Condition) { "PASS  $Name" } else { $failures.Add($Name); "FAIL  $Name  $Detail" }
}
function Invoke-Msi {
    param([string]$Label, [string[]]$Arguments)
    $list = $Arguments + @('/qn','/norestart','/l*v',"`"$LogDirectory\$Label.log`"")
    (Start-Process -FilePath "$env:SystemRoot\System32\msiexec.exe" -ArgumentList $list -PassThru -Wait).ExitCode
}
function Get-UserPath {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
    try {
        if ($key.GetValueNames() -notcontains 'Path') { return 'absent' }
        "$($key.GetValueKind('Path'))|$($key.GetValue('Path','','DoNotExpandEnvironmentNames'))"
    } finally { $key.Dispose() }
}
function Write-UserPath {
    param([string]$Kind, [string]$Value)
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    try { if ($Kind) { $key.SetValue('Path',$Value,$Kind) } else { $key.DeleteValue('Path',$false) } } finally { $key.Dispose() }
}
function Get-Tree {
    param([string]$Path)
    if (!(Test-Path -LiteralPath $Path)) { return '' }
    (Get-ChildItem -LiteralPath $Path -Recurse -File | Sort-Object FullName | ForEach-Object {
        "$($_.FullName.Substring($Path.Length)) $((Get-FileHash -LiteralPath $_.FullName).Hash)" }) -join "`n"
}
function Get-Registration {
    $com = New-Object -ComObject WindowsInstaller.Installer
    # 2 is an ordinary per-user product and 4 a machine-wide one.
    @(foreach ($code in $com.RelatedProducts($family)) {
        foreach ($context in 1,2,4) {
            foreach ($product in $com.ProductsEx($code,'',$context)) { "${context}:$($product.InstallProperty('VersionString'))" }
        }
    }) -join ','
}
function Invoke-Installed {
    # Start from the saved PATH, as a new terminal window would. Leave the current folder,
    # because cmd.exe looks there first and a source checkout has its own shellwave.cmd.
    param([string]$ShellHost, [string]$Command)
    $saved = $env:PATH
    $env:SHELLWAVE_PS = $ShellHost
    $env:PATH = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
    Push-Location -LiteralPath $env:SystemRoot
    try {
        $found = @(& "$env:SystemRoot\System32\cmd.exe" /d /c 'where shellwave.cmd 2>nul')
        if ($found.Count -ne 1 -or $found[0] -ne "$folder\shellwave.cmd") {
            return [pscustomobject]@{ code=-1; text="A new terminal would find: $($found -join ', ')" }
        }
        $text = & "$env:SystemRoot\System32\cmd.exe" /d /c "shellwave $Command 2>&1"
        [pscustomobject]@{ code=$LASTEXITCODE; text=($text -join "`n") }
    } finally { Pop-Location; $env:PATH = $saved; $env:SHELLWAVE_PS = $null }
}
function Write-BrokenInstaller {
    # Fail after files and PATH were written, to check that Windows Installer puts everything back.
    param([string]$Source, [string]$Destination)
    Copy-Item -LiteralPath $Source -Destination $Destination
    (Get-Item -LiteralPath $Destination).IsReadOnly = $false
    $com = New-Object -ComObject WindowsInstaller.Installer
    $database = $com.OpenDatabase($Destination,1)
    foreach ($sql in "INSERT INTO ``CustomAction`` (``Action``,``Type``,``Target``) VALUES ('TestFailure',19,'Test failure')",
        "INSERT INTO ``InstallExecuteSequence`` (``Action``,``Sequence``) VALUES ('InstallExecute',6598)",
        "INSERT INTO ``InstallExecuteSequence`` (``Action``,``Sequence``) VALUES ('TestFailure',6599)") {
        $view = $database.OpenView($sql)
        $view.Execute()
        $view.Close()
        $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($view)
    }
    $database.Commit()
    foreach ($object in $database,$com) { $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($object) }
}

$originalPath = Get-UserPath
try {
    $zip = Join-Path $work.FullName 'zip'
    Expand-Archive -LiteralPath $Archive -DestinationPath $zip
    $current = Join-Path $work.FullName 'current.msi'
    $previous = Join-Path $work.FullName 'previous.msi'
    $broken = Join-Path $work.FullName 'broken.msi'
    Copy-Item -LiteralPath $Installer -Destination $current
    Copy-Item -LiteralPath $PreviousInstaller -Destination $previous
    $cases = @(@{name='synthetic';path=$previous})
    if ($PublishedInstaller) {
        $public = Join-Path $work.FullName 'published.msi'
        Copy-Item -LiteralPath $PublishedInstaller -Destination $public
        if ((Get-FileHash -LiteralPath $public -Algorithm SHA256).Hash -ne '046D903DF71A6DEE48ED7C06229BCFB7181D1D90CA4C0AFDCE4B4BFA560E35D1') {
            throw 'Expected the published ShellWave CLI 0.5.0 x64 MSI.'
        }
        $cases += @{name='published';path=$public}
    }
    Write-BrokenInstaller -Source $current -Destination $broken
    $version = (Import-PowerShellDataFile -LiteralPath "$zip\ShellWave.psd1").ModuleVersion
    $hosts = @($legacy) + @($PowerShell7 | Where-Object { $_ })
    $start = '%USERPROFILE%\bin;C:\Test Tools'
    Write-UserPath ExpandString $start

    $system = Get-CimInstance Win32_OperatingSystem
    "$($system.Caption) $($system.Version) $($system.OSArchitecture)"
    '--- first installation'
    $code = Invoke-Msi install @('/i',"`"$current`"")
    Assert-That 'installs silently' ($code -eq 0) -Detail "exit $code"
    $expected = Get-Tree $zip
    Assert-That 'installs exactly the release files' ((Get-Tree $folder) -eq $expected)
    Assert-That 'adds PATH once and keeps variables unexpanded' ((Get-UserPath) -eq "ExpandString|$start;$folder") -Detail (Get-UserPath)
    Assert-That 'registers one per-user product' ((Get-Registration) -eq "2:$version") -Detail (Get-Registration)
    # Windows Installer can list a per-user product under either root.
    $entry = @(foreach ($hive in 'HKCU:','HKLM:') {
        Get-ItemProperty "$hive\Software\Microsoft\Windows\CurrentVersion\Uninstall\*" -ErrorAction SilentlyContinue |
            Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -eq 'ShellWave CLI' }
    })
    Assert-That 'appears in Installed apps' ($entry.Count -eq 1 -and $entry[0].Publisher -eq 'ShellWave LLC' -and $entry[0].DisplayVersion -eq $version -and
        "$($entry[0].InstallLocation)".TrimEnd('\') -eq $folder) -Detail "$($entry | Out-String)"
    foreach ($shellHost in $hosts) {
        $name = Split-Path $shellHost -Leaf
        $run = Invoke-Installed $shellHost 'version'
        Assert-That "shellwave runs from a new terminal with $name" ($run.code -eq 0 -and $run.text -eq "ShellWave CLI $version") -Detail "$($run.code) $($run.text)"
        $run = Invoke-Installed $shellHost 'doctor --json --quiet --provider direct'
        Assert-That "doctor answers with $name" ($run.text -match '"command":\s*"doctor"') -Detail "$($run.code) $($run.text)"
        $run = Invoke-Installed $shellHost 'self-update'
        Assert-That "self-update leaves it alone with $name" ($run.code -eq 1 -and $run.text -match 'Windows installer') -Detail "$($run.code) $($run.text)"
    }
    $message = ''
    try { & "$zip\install.ps1" -SourcePath $zip } catch { $message = "$_" }
    Assert-That 'the PowerShell installer leaves it alone' ($message -match 'Windows installer' -and (Get-Tree $folder) -eq $expected) -Detail $message

    '--- repair and repeat'
    [IO.File]::Delete("$folder\src\Core.ps1")
    [IO.File]::AppendAllText("$folder\shellwave.cmd",'rem changed')
    $code = Invoke-Msi repair @('/fa',"`"$current`"")
    Assert-That 'repair restores missing and changed files' ($code -eq 0 -and (Get-Tree $folder) -eq $expected) -Detail "exit $code"
    $code = Invoke-Msi repeat @('/i',"`"$current`"")
    Assert-That 'installing again changes nothing' ($code -eq 0 -and (Get-Tree $folder) -eq $expected -and
        (Get-UserPath) -eq "ExpandString|$start;$folder" -and (Get-Registration) -eq "2:$version") -Detail "exit $code $(Get-UserPath)"

    '--- removal'
    $settings = Join-Path $env:APPDATA 'ShellWave\cli'
    $null = New-Item -ItemType Directory -Path $settings -Force
    [IO.File]::WriteAllText("$settings\config.json",'{"ascii":true}')
    [IO.File]::WriteAllText("$folder\src\Later.ps1",'# added after installation')
    $code = Invoke-Msi uninstall @('/x',"`"$current`"")
    Assert-That 'uninstalls completely' ($code -eq 0 -and !(Test-Path -LiteralPath $folder) -and !(Get-Registration) -and
        !(Test-Path 'HKCU:\Software\ShellWave\CLI')) -Detail "exit $code"
    Assert-That 'puts PATH back exactly' ((Get-UserPath) -eq "ExpandString|$start") -Detail (Get-UserPath)
    Assert-That 'keeps personal settings' ([IO.File]::ReadAllText("$settings\config.json") -eq '{"ascii":true}')

    foreach ($case in $cases) {
        $previous = $case.path
        $label = $case.name
        "--- upgrade from $label installer"
        $code = Invoke-Msi "$label-previous" @('/i',"`"$previous`"")
        $before = Get-Tree $folder
        $old = Get-Registration
        if ($label -eq 'published') {
            Assert-That 'the original per-user 0.5.0 MSI is installed' ($code -eq 0 -and $old -eq '2:0.5.0') -Detail "exit $code $old"
        } else {
            Assert-That 'the synthetic version includes a script this one dropped' ($code -eq 0 -and (Test-Path "$folder\src\Dropped.ps1") -and
                $old -eq '2:0.0.1') -Detail "exit $code $old"
        }
        $code = Invoke-Msi "$label-broken-upgrade" @('/i',"`"$broken`"")
        Assert-That 'a failed upgrade restores the older version' ($code -eq 1603 -and (Get-Tree $folder) -eq $before -and
            (Get-UserPath) -eq "ExpandString|$start;$folder" -and (Get-Registration) -eq $old) -Detail "exit $code $(Get-UserPath) $(Get-Registration)"
        if ($label -eq 'published') {
            $restored = Invoke-Installed $legacy 'version'
            Assert-That 'the restored public launcher runs' ($restored.code -eq 0 -and $restored.text -eq 'ShellWave CLI 0.5.0') -Detail $restored.text
        }
        $code = Invoke-Msi "$label-upgrade" @('/i',"`"$current`"")
        Assert-That 'upgrades to exactly the release files' ($code -eq 0 -and (Get-Tree $folder) -eq $expected) -Detail "exit $code"
        Assert-That 'keeps one product and one PATH entry' ((Get-Registration) -eq "2:$version" -and
            (Get-UserPath) -eq "ExpandString|$start;$folder") -Detail "$(Get-Registration) $(Get-UserPath)"
        $run = Invoke-Installed $legacy 'version'
        Assert-That 'the upgraded version runs' ($run.code -eq 0 -and $run.text -eq "ShellWave CLI $version") -Detail $run.text
        $code = Invoke-Msi "$label-downgrade" @('/i',"`"$previous`"")
        Assert-That 'refuses a downgrade' ($code -eq 1603 -and (Get-Tree $folder) -eq $expected) -Detail "exit $code"
        $code = Invoke-Msi "$label-upgrade-uninstall" @('/x',"`"$current`"")
        Assert-That 'uninstalls after an upgrade' ($code -eq 0 -and !(Test-Path -LiteralPath $folder) -and
            (Get-UserPath) -eq "ExpandString|$start") -Detail "exit $code $(Get-UserPath)"
    }

    '--- taking over from the PowerShell installer'
    & "$zip\install.ps1" -SourcePath $zip
    [IO.File]::WriteAllText("$folder\src\Old.ps1",'# left by an older version')
    [IO.File]::AppendAllText("$folder\src\Core.ps1","`r`n# edited")
    $before = Get-Tree $folder
    $code = Invoke-Msi broken-takeover @('/i',"`"$broken`"")
    Assert-That 'a failed takeover keeps the existing copy' ($code -eq 1603 -and (Get-Tree $folder) -eq $before -and
        (Get-UserPath) -eq "ExpandString|$start;$folder" -and !(Get-Registration)) -Detail "exit $code $(Get-UserPath)"
    $code = Invoke-Msi takeover @('/i',"`"$current`"")
    Assert-That 'replaces the existing copy' ($code -eq 0 -and (Get-Tree $folder) -eq $expected) -Detail "exit $code"
    Assert-That 'does not add PATH twice' ((Get-UserPath) -eq "ExpandString|$start;$folder") -Detail (Get-UserPath)
    $code = Invoke-Msi takeover-uninstall @('/x',"`"$current`"")
    Assert-That 'then uninstalls completely' ($code -eq 0 -and !(Test-Path -LiteralPath $folder) -and (Get-UserPath) -eq "ExpandString|$start") -Detail "exit $code $(Get-UserPath)"

    '--- unusual PATH values'
    foreach ($case in @{ kind=''; value=''; name='missing' },@{ kind='String'; value='C:\Plain'; name='plain text' },
        @{ kind='ExpandString'; value='C:\Trailing;'; name='trailing separator' }) {
        Write-UserPath $case.kind $case.value
        $before = Get-UserPath
        $code = Invoke-Msi "path-install" @('/i',"`"$current`"")
        $after = Get-UserPath
        $run = Invoke-Installed $legacy 'version'
        $code += Invoke-Msi "path-uninstall" @('/x',"`"$current`"")
        $restored = Get-UserPath
        "      $($case.name): $before -> $after -> $restored"
        Assert-That "works with a $($case.name) PATH" ($code -eq 0 -and $run.code -eq 0 -and
            $restored.TrimEnd(';').Split('|')[-1] -eq $before.TrimEnd(';').Split('|')[-1].Replace('absent',$restored.Split('|')[-1])) -Detail "exit $code $($run.text)"
    }

    if ($StandardUser) {
        '--- account without administrator rights'
        $password = [guid]::NewGuid().ToString() + 'aA1!'
        $secret = [Security.SecureString]::new()
        foreach ($char in $password.ToCharArray()) { $secret.AppendChar($char) }
        $null = New-LocalUser -Name swstandard -Password $secret
        Add-LocalGroupMember -SID S-1-5-32-545 -Member swstandard
        $public = New-Item -ItemType Directory -Path "$env:PUBLIC\shellwave-test" -Force
        Copy-Item -LiteralPath $current -Destination "$public\cli.msi"
        $script = @"
`$log = '$public\result.txt'
`$p = Start-Process msiexec.exe -ArgumentList '/i','$public\cli.msi','/qn','/norestart','/l*v','$public\install.log' -PassThru -Wait
`$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
`$installed = Test-Path "`$env:LOCALAPPDATA\Programs\ShellWaveCLI\shellwave.cmd"
`$path = [Environment]::GetEnvironmentVariable('Path','User')
`$q = Start-Process msiexec.exe -ArgumentList '/x','$public\cli.msi','/qn','/norestart' -PassThru -Wait
`$left = Test-Path "`$env:LOCALAPPDATA\Programs\ShellWaveCLI"
[IO.File]::WriteAllText(`$log,"`$(`$p.ExitCode) `$admin `$installed `$(`$path -like '*ShellWaveCLI') `$(`$q.ExitCode) `$left")
"@
        # Windows allows only 1,024 characters when starting a program as another user.
        [IO.File]::WriteAllText("$public\test.txt",$script)
        $credential = [Management.Automation.PSCredential]::new('swstandard',$secret)
        $process = Start-Process -FilePath $legacy -ArgumentList '-NoProfile','-NonInteractive','-Command',
            "`"& ([scriptblock]::Create([IO.File]::ReadAllText('$public\test.txt')))`"" `
            -Credential $credential -LoadUserProfile -WorkingDirectory $env:PUBLIC -PassThru -WindowStyle Hidden
        # Windows Sandbox can hold each unsigned installer for two minutes before it starts.
        $null = $process.WaitForExit(600000)
        $result = if (Test-Path "$public\result.txt") { [IO.File]::ReadAllText("$public\result.txt") } else { "no result, exit $($process.ExitCode)" }
        $works = $result -eq '0 False True True 0 False'
        if (!$works -and (Test-Path "$public\install.log")) {
            Select-String -LiteralPath "$public\install.log" -Pattern 'policy','DisableMSI','rejected','is not permitted' |
                Select-Object -First 12 -ExpandProperty Line
        }
        if ($system.ProductType -ne 1 -and $result -eq '1625 False False False 1605 False') {
            "SKIP  Windows Server refuses a standard account here, and nothing was installed: $result"
        } else {
            Assert-That 'installs and uninstalls without administrator rights' $works -Detail $result
        }
    }
} finally {
    $kind, $value = $originalPath -split '\|',2
    if ($kind -eq 'absent') { Write-UserPath } else { Write-UserPath $kind $value }
    Remove-Item -LiteralPath $work.FullName -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { throw "$($failures.Count) installer checks failed: $($failures -join '; ')" }
'All installer checks passed.'
