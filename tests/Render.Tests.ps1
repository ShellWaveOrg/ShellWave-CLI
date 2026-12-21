BeforeAll {
    . "$PSScriptRoot/../src/Render.ps1"
    . "$PSScriptRoot/../src/Theme.ps1"

}

Describe 'Terminal row updates' {
    It 'clears stale tails and invalidates the entire viewport on a fresh screen' {
        $caps = @{ vt=$true }
        $esc = [char]27
        $rows = @('one','','x')
        Format-SwScreenUpdate $rows @('one','two','xyz') $caps | Should -BeExactly "$esc[2;1H$esc[K$esc[3;1Hx$esc[K"
        Format-SwScreenUpdate $rows $null $caps | Should -BeExactly "$esc[1;1Hone$esc[K$esc[2;1H$esc[K$esc[3;1Hx$esc[K"
    }
    It 'clips wide paths and surrogate pairs after removing terminal controls' {
        $caps = @{ vt=$false }
        Format-SwText "a$([char]27)[2J東京b" -Capabilities $caps -Limit 4 | Should -BeExactly 'a東'
        Format-SwText ('a' + [char]::ConvertFromUtf32(128512)) -Capabilities $caps -Limit 2 | Should -BeExactly 'a'
    }
}

Describe 'Terminal row layout' {
    It 'aligns cells by display width and fills a selected row' {
        $caps = @{ vt=$true; colorDepth='none'; glyphs='ascii' }
        Format-SwRow -Width 14 -Capabilities $caps -Cells @(@('東京',6,'dim'),@('end',0,'')) | Should -BeExactly '東京  end'
        Format-SwRow -Width 14 -Capabilities $caps -Selected -Cells @(@('東京東京',6,''),@('end',0,'')) | Should -BeExactly '東..  end     '
        Format-SwRow -Width 6 -Capabilities $caps -Cells @(,@('abcdefgh',0,'')) | Should -BeExactly 'abcd..'
        $caps.colorDepth = '16'
        $esc = [char]27
        Format-SwRow -Width 4 -Capabilities $caps -Selected -Cells @(,@("a$esc[31mb",0,'ok')) |
            Should -BeExactly "$esc[30;46mab$esc[0m$esc[30;46m  $esc[0m"
    }
    It 'keeps the end of a long path and never splits a character' {
        Limit-SwText -Text 'C:\one\two\project' -Limit 10 -Mark '..' -Tail | Should -BeExactly '..\project'
        Limit-SwText -Text ('ab' + [char]::ConvertFromUtf32(128512)) -Limit 1 -Tail | Should -BeExactly ''
        Limit-SwText -Text 'short' -Limit 5 -Mark '..' -Tail | Should -BeExactly 'short'
    }
}

Describe 'ShellWave console capabilities' {
    BeforeEach {
        $savedEnv = @{}
        foreach ($key in 'CI','NO_COLOR','TERM','COLORTERM','WT_SESSION','SSH_CONNECTION','SSH_TTY','COLORFGBG','SHELLWAVE_THEME') {
            $savedEnv[$key] = [Environment]::GetEnvironmentVariable($key)
            [Environment]::SetEnvironmentVariable($key, $null)
        }
        $consoleInfo = @{
            redirected = $false; remote = $false; ise = $false; readable = $true
            supportsVT = $true; width = 119; height = 40
        }
        Mock Get-SwConsoleInfo { $consoleInfo }
        Mock Enable-SwVirtualTerminal { $false }
    }
    AfterEach {
        foreach ($key in $savedEnv.Keys) {
            [Environment]::SetEnvironmentVariable($key, $savedEnv[$key])
        }
    }

    It 'avoids VT setup and controls for <reason>' -ForEach @(
        'redirected','remote','ise','CI','dumb','Json','Quiet' | ForEach-Object { @{ reason = $_ } }
    ) {
        $options = @{}
        $consoleInfo.supportsVT = $false
        switch ($reason) {
            CI { $env:CI = 'true' }
            dumb { $env:TERM = 'dumb' }
            Json { $options.Json = $true }
            Quiet { $options.Quiet = $true }
            default { $consoleInfo[$reason] = $true }
        }
        $caps = Get-SwCapabilities -Options $options
        $caps.interactive | Should -BeFalse
        $caps.canReadKey | Should -BeFalse
        $caps.isRedirected | Should -Be ($reason -eq 'redirected')
        $caps.isRemoting | Should -Be ($reason -eq 'remote')
        $caps.vt | Should -BeFalse
        $caps.glyphs | Should -Be ascii
        $caps.colorDepth | Should -Be none
        Get-SwControl -Name enter -Capabilities $caps | Should -BeExactly ''
        Should -Invoke Enable-SwVirtualTerminal -Times 0 -Exactly
    }

    It 'detects dimensions, palette and independent ASCII and color overrides' {
        $caps = Get-SwCapabilities @{}
        $caps.width | Should -Be 119
        $caps.height | Should -Be 40
        $caps.canReadKey | Should -BeTrue
        $caps.colorDepth | Should -Be truecolor
        $caps.theme | Should -Be dark
        # A remote terminal is not the local console host. Make no assumption.
        $env:SSH_CONNECTION = 'test'
        (Get-SwCapabilities @{}).colorDepth | Should -Be '16'
        $env:TERM = 'xterm-256color'
        (Get-SwCapabilities @{}).colorDepth | Should -Be '256'
        $env:WT_SESSION = 'test'
        $caps = Get-SwCapabilities @{ Ascii = $true }
        $caps.glyphs | Should -Be ascii
        $caps.colorDepth | Should -Be truecolor
        $caps = Get-SwCapabilities @{ NoColor = $true }
        $caps.vt | Should -BeTrue
        $caps.glyphs | Should -Be unicode
        $caps.colorDepth | Should -Be none
        $env:NO_COLOR = '1'
        (Get-SwCapabilities @{}).colorDepth | Should -Be none
        Should -Invoke Enable-SwVirtualTerminal -Times 0 -Exactly
    }

    It 'chooses a light theme only from an explicit setting or a passive hint' {
        Get-SwTheme -Background 'Black' | Should -Be dark
        Get-SwTheme -Background 'White' | Should -Be light
        $env:WT_SESSION = 'test'
        Get-SwTheme -Background 'White' | Should -Be dark
        $env:COLORFGBG = '0;15'
        Get-SwTheme | Should -Be light
        $env:SHELLWAVE_THEME = 'dark'
        Get-SwTheme | Should -Be dark
        $env:SHELLWAVE_THEME = 'other'
        Get-SwTheme | Should -Be light
    }

    It 'plays motion only on a capable local terminal and honors both preferences' {
        $caps = [pscustomobject]@{ vt=$true; isRemoting=$false }
        $saved = $env:SHELLWAVE_MOTION
        try {
            $env:SHELLWAVE_MOTION = $env:SSH_CONNECTION = $env:SSH_TTY = $null
            Mock Get-SwMotionSetting { $true }
            Test-SwMotion $caps | Should -BeTrue
            Mock Get-SwMotionSetting { $false }
            Test-SwMotion $caps | Should -BeFalse
            $env:SHELLWAVE_MOTION = 'on'
            Test-SwMotion $caps | Should -BeTrue
            $env:SHELLWAVE_MOTION = 'off'
            Mock Get-SwMotionSetting { $true }
            Test-SwMotion $caps | Should -BeFalse
            $env:SHELLWAVE_MOTION = 'on'
            $env:SSH_CONNECTION = 'test'
            Test-SwMotion $caps | Should -BeFalse
            $env:SSH_CONNECTION = $null
            $caps.vt = $false
            Test-SwMotion $caps | Should -BeFalse
        } finally { $env:SHELLWAVE_MOTION = $saved; $env:SSH_CONNECTION = $env:SSH_TTY = $null }
    }

    It 'falls back safely without VT, keys or RawUI dimensions' {
        $consoleInfo.supportsVT = $consoleInfo.readable = $false
        $consoleInfo.width = $consoleInfo.height = 0
        $caps = Get-SwCapabilities @{}
        $caps.width | Should -Be 80
        $caps.height | Should -Be 24
        $caps.canReadKey | Should -BeFalse
        $caps.glyphs | Should -Be box
        $caps.colorDepth | Should -Be none
        Should -Invoke Enable-SwVirtualTerminal -Times 1 -Exactly
    }

    It 'disables key input without usable RawUI even if KeyAvailable works' {
        $consoleInfo.width = $consoleInfo.height = 0
        Mock Get-SwLegacyConsole { throw 'Unexpected snapshot' }
        (Get-SwCapabilities @{}).canReadKey | Should -BeFalse
        Should -Invoke Get-SwLegacyConsole -Times 0 -Exactly
    }

    It 'restores the saved handle and flags once for the matching capability object' {
        Mock Invoke-SwConsoleModeChange { $true }
        $caps = Get-SwCapabilities @{}
        $script:swTerminalModes[$caps] = @{ handle = [IntPtr]42; mode = 19 }
        Restore-SwTerminal -Capabilities (Get-SwCapabilities @{})
        Should -Invoke Invoke-SwConsoleModeChange -Times 0 -Exactly
        Restore-SwTerminal -Capabilities $caps
        Restore-SwTerminal -Capabilities $caps
        Should -Invoke Invoke-SwConsoleModeChange -Times 1 -Exactly -ParameterFilter {
            $Handle -eq [IntPtr]42 -and $Mode -eq 19
        }
    }
}

Describe 'ShellWave rendering' {
    It 'does not load console interop when a real stream is redirected' -Skip:(-not ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected)) {
        $before = 'ShellWave.ConsoleMode' -as [type]
        $caps = Get-SwCapabilities -Options @{}
        $caps.isRedirected | Should -BeTrue
        $caps.interactive | Should -BeFalse
        ('ShellWave.ConsoleMode' -as [type]) | Should -Be $before
    }
    It 'strips untrusted controls before applying a trusted style' {
        $caps = @{ vt = $true; colorDepth = '16' }
        $esc = [char]27
        $message = "a$esc[2Jb$esc]0;title`ac`r`n$([char]155)31md$([char]0x202e)"
        Format-SwText $message ok $caps | Should -BeExactly "$esc[92mabcd$esc[0m"
        $caps.vt = $false
        Format-SwText $message ok $caps | Should -BeExactly 'abcd'
        Format-SwText '' ok $caps | Should -BeExactly ''
    }

    It 'provides all three glyph tiers' {
        foreach ($name in 'ok','warn','error','info','selected','empty','pointer','line','strong','active','inactive','more') {
            Get-SwGlyph $name @{glyphs='ascii'} | Should -Match '^[ -~]+$'
            Get-SwGlyph $name @{glyphs='unicode'} | Should -Not -BeNullOrEmpty
        }
        Get-SwGlyph line @{glyphs='box'} | Should -BeExactly '─'
    }

    It 'pairs alternate buffer and cursor controls even with color disabled' {
        $esc = [char]27
        $caps = @{ interactive = $true; vt = $true; colorDepth = 'none' }
        Get-SwControl enter $caps | Should -BeExactly "$esc[?1049h$esc[?25l"
        Get-SwControl leave $caps | Should -BeExactly "$esc[0m$esc[?25h$esc[?1049l"
        Get-SwControl home $caps | Should -BeExactly "$esc[H"
        Get-SwControl erase $caps | Should -BeExactly "$esc[2J"
        Get-SwControl reset $caps | Should -BeExactly "$esc[0m"
    }
}

Describe 'Legacy console screen preservation' {
    BeforeEach {
        $script:legacyCaps = [pscustomobject]@{ interactive = $true; vt = $false }
        $ui = [pscustomobject]@{
            WindowPosition = [System.Management.Automation.Host.Coordinates]::new(0, 17)
            CursorPosition = [System.Management.Automation.Host.Coordinates]::new(8, 20)
            WindowSize = [System.Management.Automation.Host.Size]::new(80, 24)
            ForegroundColor = 'White'
            BackgroundColor = 'Black'
            Cells = [System.Management.Automation.Host.BufferCell[,]]::new(24,80)
            Writes = @()
            FailRead = $false
            FailWrite = $false
        }
        $ui | Add-Member ScriptMethod GetBufferContents {
            param($Rect)
            if ($this.FailRead -or $Rect.Top -ne 17) { throw 'Unavailable' }
            $this.Cells[0,0] = [System.Management.Automation.Host.BufferCell]::new(
                'A','Yellow','Blue','Complete')
            return ,$this.Cells
        }
        $ui | Add-Member ScriptMethod SetBufferContents {
            param($Target,$Value)
            if ($this.FailWrite) { throw 'Unavailable' }
            $this.Writes += @{ target = $Target; value = $Value }
        }
        $legacy = @{ ui = $ui; visible = $false }
        Mock Get-SwLegacyConsole { $legacy }
        Mock Invoke-SwCursorVisibility { }
    }

    It 'paints the entire legacy viewport once without a separate erase or idle writes' {
        $ui | Add-Member ScriptMethod NewBufferCellArray {
            param($Lines,$Foreground,$Background)
            if ($Foreground -ne $this.ForegroundColor -or $Background -ne $this.BackgroundColor) { throw 'Unexpected palette.' }
            return ,([System.Management.Automation.Host.BufferCell[,]]::new($Lines.Count,$Lines[0].Length))
        }
        $null = Get-SwControl enter $script:legacyCaps
        $rows = @('') + @('Hello') * 23
        Write-SwScreen $rows $null $script:legacyCaps
        Write-SwScreen $rows $rows $script:legacyCaps
        $ui.Writes.Count | Should -Be 2
        $ui.Writes[1].value.GetLength(0) | Should -Be 24
        $ui.Writes[1].value.GetLength(1) | Should -Be 80
        $null = Get-SwControl leave $script:legacyCaps
    }

    It 'restores the original cells, position and cursor visibility <initial>' -ForEach @(
        @{ initial = $false }, @{ initial = $true }
    ) {
        $legacy.visible = $initial
        Get-SwControl enter $script:legacyCaps | Should -BeExactly ''
        Get-SwControl home $script:legacyCaps | Should -BeExactly ''
        $ui.CursorPosition.Y | Should -Be 17
        Get-SwControl erase $script:legacyCaps | Should -BeExactly ''
        Get-SwControl leave $script:legacyCaps | Should -BeExactly ''
        Get-SwControl leave $script:legacyCaps | Should -BeExactly ''
        $ui.Writes.Count | Should -Be 3
        $ui.Writes[1].target.Bottom | Should -Be 40
        $ui.Writes[2].target.Y | Should -Be 17
        $ui.Writes[2].value[0,0].Character | Should -Be 'A'
        $ui.Writes[2].value[0,0].BackgroundColor | Should -Be Blue
        $ui.CursorPosition.X | Should -Be 8
        $ui.CursorPosition.Y | Should -Be 20
        Should -Invoke Invoke-SwCursorVisibility -Exactly -Times 2
        $expected = if ($initial) { 1 } else { 0 }
        Should -Invoke Invoke-SwCursorVisibility -Exactly -Times $expected -ParameterFilter { $Visible }
    }

    It 'rejects <failure> before any screen changes' -ForEach @(
        @{ failure = 'read error' }, @{ failure = 'write error' }, @{ failure = 'partial snapshot' }, @{ failure = 'missing RawUI' }
    ) {
        switch ($failure) {
            'write error' { $ui.FailWrite = $true }
            'read error' { $ui.FailRead = $true }
            'partial snapshot' { $ui.Cells = [System.Management.Automation.Host.BufferCell[,]]::new(1,1) }
            'missing RawUI' { $legacy.ui = $null }
        }
        { Get-SwControl enter $script:legacyCaps } | Should -Throw '3: *shellwave status*'
        Get-SwControl leave $script:legacyCaps | Should -BeExactly ''
        $ui.Writes.Count | Should -Be 0
        $ui.CursorPosition.X | Should -Be 8
        Should -Invoke Invoke-SwCursorVisibility -Times 0 -Exactly
    }

    It 'restores old cells before snapshotting a larger window' {
        $null = Get-SwControl enter $script:legacyCaps
        $ui.WindowSize = [System.Management.Automation.Host.Size]::new(90,26)
        $ui.Cells = [System.Management.Automation.Host.BufferCell[,]]::new(26,90)
        $null = Get-SwControl home $script:legacyCaps
        $null = Get-SwControl erase $script:legacyCaps
        $null = Get-SwControl leave $script:legacyCaps
        $ui.Writes[1].value.GetLength(1) | Should -Be 80
        $ui.Writes[2].target.Right | Should -Be 89
        $ui.Writes[3].value.GetLength(1) | Should -Be 90
    }

    It 'still restores cursor state if the screen write fails during cleanup' {
        $legacy.visible = $true
        $null = Get-SwControl enter $script:legacyCaps
        $null = Get-SwControl home $script:legacyCaps
        $ui.FailWrite = $true
        { Get-SwControl leave $script:legacyCaps } | Should -Throw '3: *shellwave status*'
        $ui.CursorPosition.X | Should -Be 8
        Should -Invoke Invoke-SwCursorVisibility -Exactly -Times 1 -ParameterFilter { $Visible }
    }
}
