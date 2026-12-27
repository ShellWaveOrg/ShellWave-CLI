# Shared by the unsigned builder and final, externally signed publication gate.
function Assert-SwWixVersion {
    param([string]$WixPath)
    if (!(Test-Path -LiteralPath $WixPath -PathType Leaf)) {
        throw "WiX 4.0.6 not found. Run: dotnet tool install wix --version 4.0.6 --tool-path .tools\wix"
    }
    if ("$(& $WixPath --version)" -notmatch '\A4\.0\.6(\+|\z)') { throw 'Use WiX 4.0.6.' }
}

function Invoke-SwWix {
    param([string]$WixPath,[string[]]$Arguments)
    $output = & $WixPath @Arguments 2>&1
    if ($LASTEXITCODE) { throw "WiX failed ($LASTEXITCODE).`n$($output -join "`n")" }
    if ("$output" -match ': warning ') { throw "WiX reported a warning.`n$($output -join "`n")" }
}

function Assert-SwSignedSource {
    param([string]$Reference,[string]$Candidate)
    # Windows verifies trust separately. Here only an appended Authenticode
    # comment block may differ from the reviewed, unsigned UTF-8 source.
    $utf8 = [Text.UTF8Encoding]::new($false,$true)
    $original = $utf8.GetString([IO.File]::ReadAllBytes($Reference))
    $signed = $utf8.GetString([IO.File]::ReadAllBytes($Candidate))
    $marker = '# SIG # Begin signature block'
    if ($original[0] -ne [char]0xFEFF -or $original.Contains($marker)) {
        throw "Expected unsigned UTF-8 BOM reference $Reference."
    }
    if (!$signed.StartsWith($original,[StringComparison]::Ordinal)) {
        throw "Signed script differs from reviewed source $Reference."
    }
    $suffix = $signed.Substring($original.Length)
    if (!$original.EndsWith([string][char]10,[StringComparison]::Ordinal) -and !$suffix.StartsWith("`r`n")) {
        throw "Missing signature line break for $Reference."
    }
    if ($suffix -cnotmatch '\A(?:\r?\n)?# SIG # Begin signature block\r?\n(?:# [A-Za-z0-9+/=]+\r?\n)+# SIG # End signature block(?:\r?\n)?\z') {
        throw "Unexpected content after reviewed source $Reference."
    }
}

function Assert-SwInstallerPayload {
    param([string]$Installer,[string]$Stage,[string]$WixPath,[string]$Work)
    $Work = [IO.Path]::GetFullPath($Work).TrimEnd([IO.Path]::DirectorySeparatorChar)
    $ids = @{}
    foreach ($group in @{ include='root'; folder=$Stage },@{ include='source'; folder="$Stage\src" }) {
        foreach ($file in Get-ChildItem -LiteralPath $group.folder -File -Force) {
            $id = "$($group.include)_$($file.Name -replace '[^A-Za-z0-9_.]','_')"
            if ($ids.ContainsKey($id)) { throw "Duplicate installer file ID $id." }
            $ids[$id] = $file.FullName
        }
    }
    # Read the finished installer back and compare every file with the release ZIP.
    Invoke-SwWix -WixPath $WixPath -Arguments @('msi','decompile',$Installer,'-x',"$work\check",'-o',"$work\check.wxs")
    $packed = @(Get-ChildItem -LiteralPath "$work\check\File" -File -Force -Recurse)
    if ($packed.Count -ne $ids.Count) { throw "The installer has $($packed.Count) files. The ZIP has $($ids.Count)." }
    foreach ($file in $packed) {
        if (!$ids.ContainsKey($file.Name) -or $file.DirectoryName -ne "$Work\check\File" -or
            (Get-FileHash -LiteralPath $file.FullName).Hash -ne (Get-FileHash -LiteralPath $ids[$file.Name]).Hash) {
            throw "The installer changed $($file.Name)."
        }
        $ids.Remove($file.Name)
    }
}

function Get-SwMsiProperty {
    param([string]$Path, [string[]]$Name)
    $com = New-Object -ComObject WindowsInstaller.Installer
    $invoke = { param($Target,$Member,$Kind,$Values) $Target.GetType().InvokeMember($Member,$Kind,$null,$Target,$Values) }
    $database = & $invoke $com 'OpenDatabase' 'InvokeMethod' @($Path,0)
    $result = @{}
    foreach ($item in $Name) {
        $view = & $invoke $database 'OpenView' 'InvokeMethod' @("SELECT ``Value`` FROM ``Property`` WHERE ``Property``='$item'")
        $null = & $invoke $view 'Execute' 'InvokeMethod' $null
        $record = & $invoke $view 'Fetch' 'InvokeMethod' $null
        if (!$record) { throw "The installer has no $item." }
        $result[$item] = & $invoke $record 'StringData' 'GetProperty' @(1)
        $null = & $invoke $view 'Close' 'InvokeMethod' $null
        foreach ($object in $record,$view) { $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($object) }
    }
    foreach ($object in $database,$com) { $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($object) }
    $result
}

function Get-SwReleaseIdentity {
    param([string]$Msi,[string]$Version)
    $info = Get-SwMsiProperty -Path $msi -Name ProductName,ProductVersion,ProductCode,UpgradeCode,Manufacturer
    if ($info.ProductName -cne 'ShellWave CLI' -or $info.Manufacturer -cne 'ShellWave LLC' -or
        $info.UpgradeCode -ne '{FECF6598-EC58-4B0B-8E9A-506F81808361}' -or
        $info.ProductVersion -cne $version -or [IO.Path]::GetFileName($msi) -cne "ShellWave.CLI-$version-x64.msi") {
        throw 'Use the ShellWave CLI installer matching this release, publisher and upgrade code.'
    }
    return $info
}
