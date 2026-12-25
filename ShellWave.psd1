@{
    RootModule = 'ShellWave.psm1'
    ModuleVersion = '0.4.99'
    GUID = 'e62b869f-3ffd-4112-ad73-c8e63231061b'
    Author = 'ShellWave'
    Copyright = 'Copyright 2026 ShellWave CLI contributors'
    PrivateData = @{
        PSData = @{
            LicenseUri = 'https://www.apache.org/licenses/LICENSE-2.0'
            Tags = @('Windows','CLI','TUI','WinGet')
        }
    }
    Description = 'Inspect and manage ShellWave from a Windows terminal.'
    PowerShellVersion = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport = @('Invoke-SwCli', 'Invoke-SwCommand')
    AliasesToExport = @()
    CmdletsToExport = @()
    VariablesToExport = @()
}
