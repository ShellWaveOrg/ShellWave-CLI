BeforeAll {
    . "$PSScriptRoot/../src/Inspect.ps1"
    . "$PSScriptRoot/../src/Manifest.ps1"
    . "$PSScriptRoot/../src/Direct.ps1"
    function Write-SwLog { }
    function Get-SwComponent { param($Name) throw "Unexpected inventory request for $Name" }
}

Describe 'Read-SwManifest' {
    BeforeEach { $script:path = Join-Path $TestDrive 'manifest.json' }

    It 'preserves empty and single component arrays and typed settings' {
        '{"schemaVersion":1,"components":[],"settings":{}}' | Set-Content $path
        (Read-SwManifest $path).components.Count | Should -Be 0
        $doc = '{"schemaVersion":1,"components":[{"name":"connect","state":"present","version":"1.2.3.4","wingetId":"Example.Test","url":"https://example.org/test?x=a","sha256":"HASH"}],"settings":{"ascii":false,"noColor":true,"provider":"auto","logLevel":"info"}}'
        $doc.Replace('HASH',('a'*64)) | Set-Content $path
        $manifest = Read-SwManifest $path
        $manifest.components.Count | Should -Be 1
        $manifest.settings.ascii | Should -BeFalse
        $manifest.components[0].version | Should -Be '1.2.3.4'
    }

    It 'accepts a version without a URL and both component states' {
        '{"schemaVersion":1,"components":[{"name":"desktop","state":"present","version":"1.2"},{"name":"connect","state":"absent"}]}' | Set-Content $path
        (Read-SwManifest $path).components.Count | Should -Be 2
    }

    It 'rejects malformed manifests with a usage error' -ForEach @(
        '{"schemaVersion":1.0,"components":[]}'
        '{"schemaVersion":1,"components":{}}'
        '{"schemaVersion":1,"components":[],"extra":true}'
        '{"schemaVersion":1,"components":[],"settings":{"provider":"foo"}}'
        '{"schemaVersion":1,"components":[],"settings":{"ascii":"false"}}'
        '{"schemaVersion":1,"components":[],"settings":{"other":true}}'
        '{"schemaVersion":1,"components":[],"components":[]}'
        '{"schemaVersion":1,"components":[],}'
        '{"schemaVersion":1,"components":[{"name":"desktop","state":"present"},{"name":"desktop","state":"absent"}]}'
        '[{"schemaVersion":1,"components":[]}]'
    ) {
        $_ | Set-Content $path
        { Read-SwManifest $path } | Should -Throw '2:*'
    }

    It 'rejects invalid entry fields' -ForEach @(
        '"version":"1"'
        '"version":"1.2-beta"'
        '"wingetId":"example"'
        '"version":"1.2","url":"https://example.org"'
        '"sha256":"HASH"'
        '"sha256":"HASH","url":"https://example.org"'
        '"version":"1.2","sha256":"HASH","url":"http://example.org"'
        '"version":"1.2","sha256":"HASH","url":"https://user:secret@example.org"'
        '"version":"1.2","sha256":"bad","url":"https://example.org"'
        '"unknown":true'
    ) {
        ('{"schemaVersion":1,"components":[{"name":"desktop","state":"present",' + $_.Replace('HASH',('a'*64)) + '}]}') | Set-Content $path
        { Read-SwManifest $path } | Should -Throw '2:*'
    }
}

Describe 'Invoke-SwDirectProvider' {
    BeforeEach {
        $script:ctx = @{Options=@{WhatIf=$false;Yes=$false}}
        $script:entry = [pscustomobject]@{
            name='desktop';version='1.2';url='https://example.org/test'
            sha256='ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
        }
        $inventory = [pscustomobject]@{name='desktop';installed=$false;version=$null;productCode=$null}
        $msiPath = Join-Path $TestDrive 'payload.msi'
        Mock Get-SwComponent { $inventory }
        Mock Get-SwDirectTempPath { $msiPath }
        Mock Save-SwDirectMsi { $Destination.Write([byte[]](97,98,99),0,3) }
        Mock Get-SwDirectMsiIdentity { @{UpgradeCode='{7D6A6BED-97E3-4F51-A5F2-AFC24F45F2CE}';ProductVersion='1.2'} }
        Mock Invoke-SwDirectMsi { 0 }
        Mock Test-SwDirectAdministrator { $false }
    }

    It 'does no staging for inventory, find, dry runs or upgrades of absent apps' {
        (Invoke-SwDirectProvider GetInstalled $entry $ctx).installed | Should -BeFalse
        (Invoke-SwDirectProvider Find $entry $ctx).version | Should -Be '1.2'
        (Invoke-SwDirectProvider Upgrade $entry $ctx).changed | Should -BeFalse
        $ctx.Options.WhatIf = $true
        (Invoke-SwDirectProvider Install $entry $ctx).changed | Should -BeFalse
        Should -Invoke Get-SwDirectTempPath -Times 0
        Should -Invoke Invoke-SwDirectMsi -Times 0
    }

    It 'verifies a pinned download, uses silent flags and cleans up' {
        $reply = Invoke-SwDirectProvider Install $entry $ctx
        $reply.message | Should -Match completed
        $reply.changed | Should -BeTrue
        Should -Invoke Invoke-SwDirectMsi -Times 1 -ParameterFilter { $Arguments -eq ('/i "{0}" /qn /norestart' -f $msiPath) }
        $msiPath | Should -Not -Exist
    }

    It 'stops before metadata access on hash mismatch' {
        $entry.sha256 = 'f'*64
        (Invoke-SwDirectProvider Install $entry $ctx).message | Should -Match SHA256
        Should -Invoke Get-SwDirectMsiIdentity -Times 0
        Should -Invoke Invoke-SwDirectMsi -Times 0
        $msiPath | Should -Not -Exist
    }

    It 'blocks incorrect family or version' {
        Mock Get-SwDirectMsiIdentity { @{UpgradeCode='other';ProductVersion='1.2'} }
        (Invoke-SwDirectProvider Install $entry $ctx).message | Should -Match mismatch
        Mock Get-SwDirectMsiIdentity { @{UpgradeCode='{7D6A6BED-97E3-4F51-A5F2-AFC24F45F2CE}';ProductVersion='2.0'} }
        (Invoke-SwDirectProvider Install $entry $ctx).message | Should -Match mismatch
        Should -Invoke Invoke-SwDirectMsi -Times 0
    }

    It 'requires coordinates, rejects downgrades and guards Connect' {
        (Invoke-SwDirectProvider Install ([pscustomobject]@{name='desktop'}) $ctx).exitCode | Should -Be 3
        $inventory.installed = $true
        $inventory.version = '2.0'
        (Invoke-SwDirectProvider Upgrade $entry $ctx).changed | Should -BeFalse
        $entry.name = 'connect'
        { Invoke-SwDirectProvider Uninstall $entry $ctx } | Should -Throw '2:*'
        $inventory.installed = $false
        (Invoke-SwDirectProvider Install $entry $ctx).exitCode | Should -Be 6
        Should -Invoke Get-SwDirectTempPath -Times 0
    }

    It 'only removes by verified product GUID and handles reboot' {
        $inventory.installed = $true
        $inventory.productCode = '{01234567-1234-1234-1234-0123456789AB} /extra'
        (Invoke-SwDirectProvider Uninstall $entry $ctx).exitCode | Should -Be 3
        Should -Invoke Invoke-SwDirectMsi -Times 0
        $inventory.productCode = '{01234567-1234-1234-1234-0123456789AB}'
        Mock Invoke-SwDirectMsi { 3010 }
        (Invoke-SwDirectProvider Uninstall $entry $ctx).exitCode | Should -Be 5
        Should -Invoke Invoke-SwDirectMsi -Times 1 -ParameterFilter { $Arguments -eq "/x $($inventory.productCode) /qn /norestart" }
    }
}
