Describe 'Final installer and ZIP publication checks' {
    BeforeAll {
        $script:repo = Split-Path $PSScriptRoot -Parent
        . "$repo\build\InstallerPayload.ps1"
        . "$repo\src\Enterprise.ps1"
        $script:version = (Import-PowerShellDataFile "$repo\ShellWave.psd1").ModuleVersion
    }
    It 'rejects a ZIP script with no timestamp at publication even when the signer matches' {
        $folder = New-Item "$TestDrive\signing" -ItemType Directory
        [IO.File]::WriteAllText("$folder\Entry.ps1",'# fixture')
        Mock Get-AuthenticodeSignature { @{Status='Valid';SignerCertificate=@{Thumbprint='a'*40}} }
        { Assert-SwReleaseSigner $folder.FullName ('a'*40) } | Should -Throw '*timestamp*'
        Mock Get-AuthenticodeSignature { @{Status='Valid';SignerCertificate=@{Thumbprint='a'*40};TimeStamperCertificate=@{Subject='fixture'}} }
        { Assert-SwReleaseSigner $folder.FullName ('a'*40) } | Should -Not -Throw
    }
    It 'accepts only an appended signature block on the reviewed UTF-8 source' {
        $reference = "$TestDrive\original.ps1"
        $candidate = "$TestDrive\candidate.ps1"
        $source = "'reviewed'`r`n"
        $block = "`r`n# SIG # Begin signature block`r`n# YWJjZA==`r`n# SIG # End signature block`r`n"
        $bom = [Text.UTF8Encoding]::new($true)
        [IO.File]::WriteAllText($reference,$source,$bom)
        [IO.File]::WriteAllText($candidate,$source+$block,$bom)
        { Assert-SwSignedSource $reference $candidate } | Should -Not -Throw
        foreach ($text in @($source,($source.ToUpperInvariant()+$block),($source+"'extra'"+$block),
            ($source+$block+"'extra'"),($source+$block+$block),($source+$block.Replace('# YWJjZA==',"'extra'")))) {
            [IO.File]::WriteAllText($candidate,$text,$bom)
            { Assert-SwSignedSource $reference $candidate } | Should -Throw
        }
        [IO.File]::WriteAllText($candidate,$source+$block,[Text.UTF8Encoding]::new($false))
        { Assert-SwSignedSource $reference $candidate } | Should -Throw '*differs*'
    }
    It 'requires the final artifact digests and a timestamped MSI before decompiling' {
        $inputs = @{
            Installer="$TestDrive\ShellWave.CLI-$version-x64.msi"
            Archive="$TestDrive\ShellWave.CLI-$version-x64.zip"
            PublisherThumbprint='a'*40; ArchiveSha256='0'*64; InstallerSha256='0'*64
        }
        foreach ($name in 'Installer','Archive') { [IO.File]::WriteAllText($inputs[$name],$name) }
        Mock Get-AuthenticodeSignature { @{Status='Valid';SignerCertificate=@{Thumbprint='a'*40}} }
        { & "$repo\verification\Test-SignedRelease.ps1" @inputs } | Should -Throw '*digest mismatch*'
        Should -Invoke Get-AuthenticodeSignature -Times 0
        foreach ($name in 'Installer','Archive') { $inputs[$name+'Sha256'] = (Get-FileHash $inputs[$name]).Hash }
        { & "$repo\verification\Test-SignedRelease.ps1" @inputs } | Should -Throw '*MSI signature timestamp*'
    }
    It 'compares the final embedded bytes, including changed and additional scripts' {
        Mock Invoke-SwWix {}
        $work = [IO.Directory]::CreateDirectory("$TestDrive\compare").FullName
        $stage = [IO.Directory]::CreateDirectory("$work\stage").FullName
        $null = [IO.Directory]::CreateDirectory("$stage\src")
        $null = [IO.Directory]::CreateDirectory("$work\check\File")
        [IO.File]::WriteAllText("$stage\src\Entry.ps1",'release')
        $file = "$work\check\File\source_Entry.ps1"
        [IO.File]::WriteAllText($file,'release')
        { Assert-SwInstallerPayload -Installer fixture -Stage $stage -WixPath fixture -Work $work } | Should -Not -Throw
        [IO.File]::WriteAllText($file,'changed')
        { Assert-SwInstallerPayload -Installer fixture -Stage $stage -WixPath fixture -Work $work } | Should -Throw '*installer changed*'
        [IO.File]::WriteAllText("$work\check\File\source_Other.ps1",'extra')
        { Assert-SwInstallerPayload -Installer fixture -Stage $stage -WixPath fixture -Work $work } | Should -Throw '*2 files*'
    }
    It 'requires a matching upgrade identity even for an identically named product' {
        Mock Get-SwMsiProperty { @{ProductName='ShellWave CLI';ProductVersion=$version;Manufacturer='ShellWave LLC';UpgradeCode='wrong'} }
        { Get-SwReleaseIdentity -Msi "ShellWave.CLI-$version-x64.msi" -Version $version } | Should -Throw '*upgrade code*'
    }
    It 'refuses ambiguous installer URLs before opening a candidate database' {
        $msi = "$TestDrive\example.msi"
        [IO.File]::WriteAllText($msi,'fixture')
        foreach ($suffix in 'different.msi','example.msi?token=x','example.msi#part') {
            { & "$repo\build\New-WingetManifest.ps1" -Installer $msi -InstallerUrl "https://example.com/$suffix" } | Should -Throw '*public HTTPS URL*'
        }
    }
}
