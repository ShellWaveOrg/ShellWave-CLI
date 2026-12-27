# Optional offline test using a trusted Desktop build and the .NET 10 SDK.
# The helper checks profile exchange and the Connect upgrade floor without contacting a service.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$DesktopCore,
    [string]$Dotnet='dotnet.exe',
    [string]$Root
)
$ErrorActionPreference = 'Stop'
if (!$Root) { $Root = Split-Path $PSScriptRoot -Parent }
$assembly = (Get-Item -LiteralPath $DesktopCore).FullName
$cli = (Get-Item -LiteralPath "$Root\shellwave.cmd").FullName
$work = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
$old = @{}
$agents = 'claude','codex','grok','opencode','hermes','goose'
$keys = @('APPDATA','LOCALAPPDATA','PROGRAMDATA','SHELLWAVE_PS','DOTNET_CLI_HOME','DOTNET_CLI_TELEMETRY_OPTOUT','DOTNET_GENERATE_ASPNET_CERTIFICATE','DOTNET_NOLOGO') +
    @($agents | ForEach-Object { 'SHELLWAVE_AGENT_' + $_.ToUpperInvariant() })
foreach ($name in $keys) { $old[$name] = [Environment]::GetEnvironmentVariable($name) }
try {
    $null = [IO.Directory]::CreateDirectory($work)
    $env:DOTNET_CLI_HOME = $work
    $env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
    $env:DOTNET_NOLOGO = '1'
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    Copy-Item -LiteralPath $assembly -Destination "$work\ShellWave.Core.dll"
    Copy-Item -LiteralPath (Join-Path ([IO.Path]::GetDirectoryName($assembly)) 'ShellWave.Policy.dll') -Destination $work
    [IO.File]::WriteAllText("$work\NuGet.Config",'<configuration><packageSources><clear /></packageSources></configuration>')
    [IO.File]::WriteAllText("$work\Bridge.csproj",'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net10.0-windows</TargetFramework></PropertyGroup>
  <ItemGroup>
    <Reference Include="ShellWave.Core"><HintPath>ShellWave.Core.dll</HintPath></Reference>
    <Reference Include="ShellWave.Policy"><HintPath>ShellWave.Policy.dll</HintPath></Reference>
  </ItemGroup>
</Project>')
    [IO.File]::WriteAllText("$work\Program.cs",'
using System.IO;
using System.Linq;
using ShellWave.Core;
if (ConnectAgent.Retained.ToString() != args[5])
    throw new InvalidDataException("Connect approval retention floor changed. Review Connect.wxs and the CLI upgrade guard.");
var input = WorkspaceProfile.Parse(File.ReadAllText(args[0]));
string[] expected = ["claude-code","codex-cli","grok-build","opencode","hermes","goose"];
if (input.Client != "Claude Code" || !expected.Order().SequenceEqual(input.Tools.Order()))
    throw new InvalidDataException("Unexpected client or agent IDs.");
var reviewers = WorkspaceProfile.Parse(File.ReadAllText(args[3]));
if (reviewers.Client != "Claude Code" || !reviewers.Tools.SequenceEqual(new[] {"codex-cli","claude-code"}))
    throw new InvalidDataException("Unexpected team order or preferred client.");
File.WriteAllText(args[4], reviewers.Export());
File.WriteAllText(args[1], WorkspaceCatalog.Template("React").Export());
File.WriteAllText(args[2], WorkspaceCatalog.Template("Web Developer").Export());')
    & $Dotnet build "$work\Bridge.csproj" --configfile "$work\NuGet.Config" -o "$work\out" --nologo -v:q
    if ($LASTEXITCODE) { throw 'Interop helper build failed.' }
    $env:APPDATA = $env:LOCALAPPDATA = $env:PROGRAMDATA = $work
    $env:SHELLWAVE_PS = (Get-Process -Id $PID).Path
    # Discovery and previews only. No agent is launched.
    foreach ($agent in $agents) {
        [Environment]::SetEnvironmentVariable("SHELLWAVE_AGENT_$($agent.ToUpperInvariant())",$env:SHELLWAVE_PS)
    }
    $json = & $cli workspace export --agent claude
    if ($LASTEXITCODE) { throw 'CLI export failed.' }
    [IO.File]::WriteAllLines("$work\cli.json",[string[]]$json)
    $json = & $cli workspace export --agents 'codex,claude' --agent claude
    if ($LASTEXITCODE) { throw 'Ordered team export failed.' }
    [IO.File]::WriteAllLines("$work\reviewers.json",[string[]]$json)
    . "$Root\src\Inspect.ps1"
    $floor = Get-SwConnectRetentionFloor
    & $Dotnet "$work\out\Bridge.dll" "$work\cli.json" "$work\desktop.json" "$work\team.json" "$work\reviewers.json" "$work\returned.json" $floor.ToString()
    if ($LASTEXITCODE) { throw 'Desktop import or template export failed.' }
    $returned = & $cli team run fixture --workspace "$work\returned.json" --text-only --what-if --json | ConvertFrom-Json
    if ($LASTEXITCODE -or $returned.data.status -ne 'planned' -or ($returned.data.tasks.agent -join ',') -cne 'codex,claude') {
        throw 'Desktop round trip changed the selected team.'
    }
    $read = & $cli workspace show --file "$work\desktop.json" --json | ConvertFrom-Json
    if ($LASTEXITCODE -or $read.data.preferredAgent -ne 'codex' -or $read.data.agents.Count -ne 1 -or
        $read.data.agents[0].agent -ne 'codex' -or 'git' -notin $read.data.otherTools) {
        throw 'CLI could not read the Desktop React template.'
    }
    $plan = & $cli team run fixture --workspace "$work\team.json" --text-only --what-if --json | ConvertFrom-Json
    if ($LASTEXITCODE -or $plan.data.status -ne 'planned' -or ($plan.data.tasks.agent -join ',') -cne 'codex,claude,opencode') {
        throw 'CLI could not preview the Desktop Web Developer team in profile order.'
    }
    "PowerShell $($PSVersionTable.PSVersion) and Desktop Core $([Reflection.AssemblyName]::GetAssemblyName($assembly).Version) profile exchange and Connect retention floor $floor passed."
} finally {
    foreach ($name in $old.Keys) { [Environment]::SetEnvironmentVariable($name,$old[$name]) }
    if ([IO.Directory]::Exists($work)) { [IO.Directory]::Delete($work,$true) }
}
