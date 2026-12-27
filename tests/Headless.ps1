# Both callers supply an unpacked release and a new, isolated user data directory.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$Directory)
$ErrorActionPreference = 'Stop'
Push-Location -LiteralPath $Directory
try {
    foreach ($verb in 'policy','setup','analytics','tasks','workspace','connect') {
        $raw = & "$Root\shellwave.cmd" $verb --json --what-if
        $reply = ($raw -join [Environment]::NewLine) | ConvertFrom-Json
        if ($LASTEXITCODE -or $reply.schemaVersion -ne 1 -or $reply.command -cne $verb -or
            $reply.exitCode -ne 0 -or $reply.changed -ne $false) {
            throw "Packaged contract failed for $verb."
        }
        $data = $reply.data
        switch ($verb) {
            policy {
                if ($data.remoteHosts -isnot [array] -or $data.managedUpdate -isnot [bool]) { throw 'Missing machine policy.' }
            }
            setup {
                if (!$data.agents.Count -or !$data.next.Count -or $data.loopback -ne 'not-checked') { throw 'Missing offline setup guidance.' }
            }
            analytics {
                if ($data.projects -isnot [array] -or $data.projects.Count -or $data.budget.status -ne 'off') { throw 'Expected empty usage with budgeting off.' }
            }
            tasks {
                if ($data.teams -isnot [array] -or $data.teams.Count) { throw 'Expected an empty team list.' }
            }
            workspace {
                if ($data.profile -ne $false -or !$data.agents.Count) { throw 'Expected workspace discovery without a profile.' }
            }
            connect {
                if ($data.sessions -isnot [array] -or $data.total -ne 0 -or $data.truncated -ne $false) { throw 'Expected no local sessions.' }
            }
        }
        "PowerShell $($PSVersionTable.PSVersion) packaged $verb passed"
    }
} finally { Pop-Location }
