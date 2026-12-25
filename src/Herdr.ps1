# ProcessStartInfo.ArgumentList is unavailable in .NET Framework. Quote each
# argument separately using the Windows native argv backslash/quote rules.
function Get-SwProcessInfo {
    param([string]$Path,[string[]]$Arguments,[string]$Directory)
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $Path
    $info.WorkingDirectory = $Directory
    $info.UseShellExecute = $false
    $info.Arguments = $(foreach ($word in $Arguments) {
        '"' + (($word -replace '(\\*)"', '$1$1\"') -replace '(\\+)$','$1$1') + '"'
    }) -join ' '
    foreach ($key in @($info.EnvironmentVariables.Keys)) {
        if ($key -match '^(HERDR_|SHELLWAVE_|RUNPOD_API_KEY$|VAST_API_KEY$)') {
            $info.EnvironmentVariables.Remove($key)
        }
    }
    return $info
}

function Enter-SwLoginGuard {
    # A console interrupt is broadcast to PowerShell as well as the child.
    # Let the child handle it normally, but keep our pipeline alive to log
    # the cancellation and return a failure even if the child exits cleanly.
    if (!('ShellWave.LoginGuard' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace ShellWave {
    public sealed class LoginGuard : IDisposable {
        private delegate bool Handler(uint signal);
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool SetConsoleCtrlHandler(Handler handler, bool add);
        private readonly Handler handler;
        private volatile bool cancelled;
        public bool Cancelled { get { return cancelled; } }
        public LoginGuard() {
            handler = OnSignal;
            if (!SetConsoleCtrlHandler(handler, true))
                throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        private bool OnSignal(uint signal) {
            if (signal > 1) return false;
            cancelled = true;
            return true;
        }
        public void Dispose() {
            SetConsoleCtrlHandler(handler, false);
        }
    }
}
'@
    }
    return [ShellWave.LoginGuard]::new()
}

function Invoke-SwConsoleChild {
    param([string]$Path,[string[]]$Arguments,[string]$Directory,[string]$HerdrConfig)
    $info = Get-SwProcessInfo -Path $Path -Arguments $Arguments -Directory $Directory
    if ($HerdrConfig) { Protect-SwHerdrEnvironment $info }
    $guard = $null
    $previousMode = $null
    $child = $null
    try {
        if (($Arguments -join ' ') -ceq 'login --device-auth') {
            # Device approval happens in a browser. Keep Ctrl+C local instead
            # of interrupting the batch shim and PowerShell simultaneously.
            $previousMode = [Console]::TreatControlCAsInput
            [Console]::TreatControlCAsInput = $true
        } elseif (($Arguments -join ' ') -in 'login','logout','auth login','auth logout','info --check') {
            $guard = Enter-SwLoginGuard
        }
        $image = Open-SwAgentImage -Path $Path
        try { $child = [Diagnostics.Process]::Start($info) }
        finally { $image.Dispose() }
        if ($null -ne $previousMode) {
            while (!$child.WaitForExit(75)) {
                if ([Console]::KeyAvailable -and [Console]::ReadKey($true).KeyChar -eq [char]3) {
                    if (!$child.HasExited) { $child.Kill() }
                    $null = $child.WaitForExit(2000)
                    return -2
                }
            }
        } else { $child.WaitForExit() }
        if ($guard -and $guard.Cancelled) { return -2 }
        return $child.ExitCode
    } finally {
        if ($null -ne $previousMode) { [Console]::TreatControlCAsInput = $previousMode }
        if ($guard) { $guard.Dispose() }
        if ($child) { $child.Dispose() }
    }
}

function Invoke-SwBackgroundProcess {
    param($Info,[switch]$Probe,[ValidateSet('grok','opencode')][string]$Metadata,[int]$TimeoutMs=8000)
    $ErrorActionPreference = 'Stop'
    $sink = $null
    $Info.CreateNoWindow = $true
    $Info.RedirectStandardOutput = $Info.RedirectStandardError = $Info.RedirectStandardInput = $true
    $child = [Diagnostics.Process]::Start($Info)
    try {
        $child.StandardInput.Close()
        $errDrain = $child.StandardError.BaseStream.CopyToAsync([IO.Stream]::Null)
        $sink = [IO.Stream]::Null
        # A malformed or incompatible native client must not grow the parent
        # without bound. Only the two metadata queries need bounded stdout.
        if (!$Probe) {
            $sink = [IO.MemoryStream]::new([byte[]]::new(2MB),$true)
            $sink.SetLength(0)
        }
        $outDrain = $child.StandardOutput.BaseStream.CopyToAsync($sink)
        $timer = [Diagnostics.Stopwatch]::StartNew()
        while (!$child.WaitForExit(100)) {
            if ($outDrain.IsFaulted -or $errDrain.IsFaulted -or $timer.ElapsedMilliseconds -ge $TimeoutMs) {
                $child.Kill()
                if ($Probe) { return -1 }
                if ($outDrain.IsFaulted) { throw '3: Native response incomplete or larger than 2 MiB.' }
                throw '3: Herdr did not respond. Check the local server.'
            }
        }
        try {
            if (!$outDrain.Wait(1500) -or !$errDrain.Wait(1500)) { throw 'incomplete' }
        } catch { throw '3: Native response incomplete or larger than 2 MiB.' }
        if ($Probe) { return $child.ExitCode }
        if ($Metadata) {
            if ($child.ExitCode -ne 0 -or !$sink.Length) { return }
            $text = [Text.UTF8Encoding]::new($false,$true).GetString($sink.ToArray())
            return ConvertFrom-SwAuthResponse -Agent $Metadata -Text $text
        }
        if ($child.ExitCode -ne 0) { throw '3: Herdr request failed. Check the local server and version.' }
        if ($sink.Length) {
            try {
                $json = [Text.UTF8Encoding]::new($false,$true).GetString($sink.ToArray())
                if (!$json.TrimStart().StartsWith('{')) { throw 'envelope' }
                $reply = ConvertFrom-Json -InputObject $json -ErrorAction Stop
                if ($reply.error -or $reply.result -isnot [pscustomobject]) { throw 'response' }
            } catch { throw '3: Invalid response from the Herdr client.' }
            return $reply.result
        }
    } finally {
        if ($sink -and !$Probe) { $sink.Dispose() }
        $child.Dispose()
    }
}

function Invoke-SwAgentProbe {
    param([string]$Path,[string[]]$Arguments,[ValidateSet('grok','opencode')][string]$Metadata)
    try {
        $info = Get-SwProcessInfo -Path $Path -Arguments $Arguments -Directory ([Environment]::GetFolderPath('UserProfile'))
        if ($Metadata -eq 'opencode') {
            # A successful list can include stale credentials. Ask v2 for warnings on
            # stderr and keep only the count and a known diagnostic, never native text.
            $major = $null
            try { $major = Get-SwOpenCodeMajor -Path $Path } catch { Write-Verbose 'OpenCode version unavailable.' }
            if ($major -eq 2) {
                $info.Arguments += ' --standalone --print-logs --log-level warn'
                $reply = Invoke-SwCapture -Info $info -TimeoutSeconds 8 -Limit 2MB
                if ($reply.exitCode -ne 0 -or $reply.overflow -or $reply.timedOut) { return }
                $meta = ConvertFrom-SwAuthResponse -Agent opencode -Text $reply.stdout
                if ($meta -and (Test-SwOpenCodeReconnect $reply.stderr)) { $meta.reconnectRequired = $true }
                return $meta
            }
        }
        if ($Metadata) { return Invoke-SwBackgroundProcess -Info $info -Metadata $Metadata }
        if (($Arguments -join ' ') -eq 'info --check') { return Invoke-SwBackgroundProcess -Info $info -Probe -TimeoutMs 30000 }
        Invoke-SwBackgroundProcess -Info $info -Probe
    } catch { return -1 }
}

function Get-SwHerdrConfig {
    Join-Path $env:LOCALAPPDATA 'ShellWave\cli\herdr.toml'
}

function Protect-SwHerdrEnvironment {
    param($Info)
    # A server can outlive the caller and host unrelated projects. Only
    # propagate Windows runtime, profile and console settings. Each agent
    # loads its own saved account when it starts.
    $keep = @(
        'SystemRoot','SystemDrive','windir','OS','ComSpec','PATH','PATHEXT','TEMP','TMP',
        'APPDATA','LOCALAPPDATA','ProgramData','ProgramFiles','ProgramFiles(x86)','ProgramW6432',
        'CommonProgramFiles','CommonProgramFiles(x86)','CommonProgramW6432','ALLUSERSPROFILE',
        'USERPROFILE','USERNAME','USERDOMAIN','HOMEDRIVE','HOMEPATH','PUBLIC','COMPUTERNAME',
        'PROCESSOR_ARCHITECTURE','PROCESSOR_IDENTIFIER','NUMBER_OF_PROCESSORS','SESSIONNAME',
        'TERM','COLORTERM','NO_COLOR','WT_SESSION','WT_PROFILE_ID','LANG','LC_ALL','TZ'
    )
    foreach ($key in @($Info.EnvironmentVariables.Keys)) {
        if ($key -notin $keep) { $Info.EnvironmentVariables.Remove($key) }
    }
    $Info.EnvironmentVariables['ComSpec'] = Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
    $Info.EnvironmentVariables['HERDR_CONFIG_PATH'] = Get-SwHerdrConfig
}

function Invoke-SwHerdr {
    param($Server,[string[]]$Words,[switch]$Raw,[int]$TimeoutSeconds=8)
    # Raw returns {exitCode,stdout,stderr,timedOut,overflow} for replies that are text or carry an error code.
    if ($Server.name -cnotmatch '^sw-[a-f0-9]{16}\z') { throw '3: Invalid Herdr identity.' }
    $exe = Resolve-SwAgent -Agent herdr
    if (!$exe) { throw '3: Install Herdr to manage this session.' }
    $info = Get-SwProcessInfo -Path $exe -Arguments (@('--session',$Server.name) + $Words) -Directory ([Environment]::GetFolderPath('UserProfile'))
    Protect-SwHerdrEnvironment $info
    $image = Open-SwAgentImage -Path $exe
    try {
        if ($Raw) { return Invoke-SwCapture -Info $info -TimeoutSeconds $TimeoutSeconds -Limit 2MB }
        Invoke-SwBackgroundProcess -Info $info
    } finally { $image.Dispose() }
}

function Test-SwHerdrServer {
    param($Server)
    if (!$Server) { return $false }
    try { $process = [Diagnostics.Process]::GetProcessById([int]$Server.processId) }
    catch [ArgumentException] { return $false }
    try { return $process.StartTime.ToUniversalTime().Ticks.ToString() -eq $Server.started }
    finally { $process.Dispose() }
}

function Invoke-SwDetachedServer {
    param($Info)
    # Framework Process.Start inherits unrelated pipeline handles even with all
    # three streams redirected. A long-lived server must inherit no handles.
    if (!('ShellWave.DetachedServer' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
namespace ShellWave {
    public static class DetachedServer {
        [StructLayout(LayoutKind.Sequential)]
        struct Startup {
            public int cb;
            public IntPtr reserved, desktop, title;
            public int x, y, width, height, cols, rows, fill, flags;
            public short show, reservedSize;
            public IntPtr extra, input, output, error;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct Child { public IntPtr process, thread; public int pid, tid; }
        [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
        static extern bool CreateProcess(string path, StringBuilder line, IntPtr ps, IntPtr ts,
            bool inherit, uint flags, byte[] env, string cwd, ref Startup startup, out Child child);
        [DllImport("kernel32.dll")]
        static extern bool CloseHandle(IntPtr handle);
        public static Process Launch(ProcessStartInfo info) {
            var keys = new string[info.EnvironmentVariables.Count];
            info.EnvironmentVariables.Keys.CopyTo(keys,0);
            Array.Sort(keys,StringComparer.OrdinalIgnoreCase);
            var block = new StringBuilder();
            foreach (string k in keys) block.Append(k).Append('=').Append(info.EnvironmentVariables[k]).Append('\0');
            byte[] env = Encoding.Unicode.GetBytes(block.Append('\0').ToString());
            var startup = new Startup { cb=Marshal.SizeOf(typeof(Startup)) };
            var line = new StringBuilder("\"" + info.FileName + "\" " + info.Arguments);
            Child child;
            // CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT
            if (!CreateProcess(info.FileName,line,IntPtr.Zero,IntPtr.Zero,false,0x08000400,
                env,info.WorkingDirectory,ref startup,out child)) throw new Win32Exception();
            try { return Process.GetProcessById(child.pid); }
            finally { CloseHandle(child.thread); CloseHandle(child.process); }
        }
    }
}
'@
    }
    [ShellWave.DetachedServer]::Launch($Info)
}

function Start-SwHerdrServer {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions','',Justification='Called only after session preview checks.')]
    param([string]$Path)
    $config = Get-SwHerdrConfig
    $shell = Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
    $toml = @"
onboarding = false
[terminal]
default_shell = '$shell'
[update]
version_check = false
manifest_check = false
[session]
resume_agents_on_restore = false
[experimental]
pane_history = false
"@
    [IO.File]::WriteAllText($config,$toml,[Text.UTF8Encoding]::new($false))
    $name = 'sw-' + [guid]::NewGuid().ToString('N').Substring(0,16)
    $info = Get-SwProcessInfo -Path $Path -Arguments @('--session',$name,'server') -Directory ([Environment]::GetFolderPath('UserProfile'))
    Protect-SwHerdrEnvironment $info
    $image = Open-SwAgentImage -Path $Path
    try { $child = Invoke-SwDetachedServer $info }
    finally { $image.Dispose() }
    try {
        $server = [pscustomobject]@{name=$name;processId=$child.Id;started=$child.StartTime.ToUniversalTime().Ticks.ToString()}
        for ($i=0; $i -lt 25 -and !$child.HasExited; $i++) {
            Start-Sleep -Milliseconds 120
            try {
                $reply = Invoke-SwHerdr $server @('pane','list')
                if ($reply.type -eq 'pane_list' -and !$child.HasExited) { return $server }
            } catch { if ($i -eq 24) { break } }
        }
        if (!$child.HasExited) { $child.Kill() }
        throw '3: Cannot start the local Herdr server. Check Herdr compatibility.'
    } finally { $child.Dispose() }
}

function Assert-SwHerdrPane {
    param($Server,$Pane)
    if ($Pane.pane_id -isnot [string] -or $Pane.pane_id -cnotmatch '^w[0-9]+:p[0-9]+\z' -or
        $Pane.terminal_id -isnot [string] -or $Pane.terminal_id -cnotmatch '^term_[A-Za-z0-9_-]{1,128}\z' -or
        $Pane.tab_id -isnot [string] -or $Pane.tab_id -cnotmatch '^w[0-9]+:t[0-9]+\z' -or
        !(Test-SwHerdrServer $Server)) { throw '3: Cannot verify the terminal identity.' }
    $reply = Invoke-SwHerdr $Server @('pane','get',$Pane.pane_id)
    $current = $reply.pane
    if ($reply.type -cne 'pane_info' -or $current.terminal_id -cne $Pane.terminal_id -or
        $current.pane_id -cne $Pane.pane_id -or $current.tab_id -cne $Pane.tab_id) {
        throw '3: Terminal changed. Refresh the session list before retrying.'
    }
}

function Open-SwHerdrPane {
    param($Server,$Record,[string]$Path)
    # cmd.exe receives only a constant program reference and validated ID tokens.
    # The absolute executable name is passed separately, never as terminal input.
    if ($Path -match '[!"\r\n]') { throw '2: Unsupported managed executable path.' }
    $reply = Invoke-SwHerdr $Server @('workspace','create','--cwd',$Record.cwd,'--label',"$($Record.agent)-$($Record.id)",'--no-focus','--env',"SW_AGENT_EXE=$Path")
    $pane = $reply.root_pane
    Assert-SwHerdrPane -Server $Server -Pane $pane
    return $pane
}

function Invoke-SwHerdrLaunch {
    param($Server,$Pane,[string]$Path,[string[]]$Arguments)
    if (@($Arguments | Where-Object { $_ -cnotmatch '^[a-zA-Z0-9_-]+\z' }).Count) {
        throw '2: Unsupported conversation identifier.'
    }
    $line = ('"%SW_AGENT_EXE%" ' + ($Arguments -join ' ') + ' & exit')
    $image = Open-SwAgentImage -Path $Path
    try {
        Assert-SwHerdrPane -Server $Server -Pane $Pane
        $null = Invoke-SwHerdr $Server @('pane','run',$Pane.pane_id,$line)
        Start-Sleep -Milliseconds 250
    } finally { $image.Dispose() }
    $snapshot = Invoke-SwHerdr $Server @('pane','list')
    if ($snapshot.type -ne 'pane_list' -or $snapshot.panes -isnot [array]) { throw '3: Cannot confirm Herdr launch.' }
    if (!($snapshot.panes | Where-Object terminal_id -eq $Pane.terminal_id)) {
        throw '3: Agent exited during startup. Check shellwave auth list and try --backend foreground.'
    }
}
