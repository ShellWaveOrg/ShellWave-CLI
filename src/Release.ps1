function Get-SwRuntimePart {
    # Imported in dependency order and packaged in exactly the same order.
    'Arguments','Render','Theme','State','Inspect','Manifest','Direct','Winget','Packages','Agent','Herdr','Sessions','SessionTools','Commands','Assist','Ask','Explain','Compare','Review','Prompts','Worktree','Context','History','Analytics','Setup','Teams','Enterprise','Workspace','Cards','Screen','Tui','Core'
}

function Test-SwReleaseModule {
    param([Parameter(Mandatory)][string]$Directory)
    # Import in a fresh runspace so the running CLI cannot mask missing files,
    # and no staged functions or module references survive the directory swap.
    $probe = [PowerShell]::Create()
    try {
        $null = $probe.AddCommand('Import-Module').AddParameter('Name',(Join-Path $Directory 'ShellWave.psd1')).AddParameter('PassThru').AddParameter('ErrorAction','Stop')
        $modules = $probe.Invoke()
        if ($probe.HadErrors -or $modules.Count -ne 1 -or
            !$modules[0].ExportedFunctions.ContainsKey('Invoke-SwCli') -or
            !$modules[0].ExportedFunctions.ContainsKey('Invoke-SwCommand')) { return $false }
        $errors = $null
        $null = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Directory 'src\Entry.ps1'),[ref]$null,[ref]$errors)
        return !$errors.Count
    } catch { return $false }
    finally { $probe.Dispose() }
}
