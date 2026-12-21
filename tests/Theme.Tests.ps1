BeforeAll {
    . "$PSScriptRoot/../src/Render.ps1"
    . "$PSScriptRoot/../src/Theme.ps1"
}

Describe 'ShellWave theme' {
    It 'matches the <tier> banner and progress at <columns> columns' -ForEach @(
        foreach ($tier in 'unicode', 'box', 'ascii') {
            foreach ($columns in 99, 100) {
                @{ tier = $tier; columns = $columns }
            }
        }
    ) {
        $caps = @{
            glyphs = $tier
            width = $columns
            colorDepth = @{ unicode = 'truecolor'; box = '256'; ascii = '16' }[$tier]
            vt = $true
            interactive = $true
        }
        $banner = Get-SwBanner -Capabilities $caps
        $banner | Should -BeOfType [string]
        $plain = $banner -replace '\x1b\[[0-9;]+m', ''
        $lines = $plain -split '\r?\n'
        $lines.Count | Should -Be 4
        $maxWidth = if ($columns -lt 100) { 80 } else { 100 }
        foreach ($line in $lines) { $line.Length | Should -BeLessThan $maxWidth }
        if ($columns -eq 100) {
            $caps.width = 99
            $narrow = (Get-SwBanner $caps) -replace '\x1b\[[0-9;]+m', ''
            $plain.Length | Should -BeGreaterThan $narrow.Length
            $caps.width = $columns
        }
        if ($tier -eq 'ascii') { $plain | Should -Not -Match '[^\x00-\x7f]' }
        if ($columns -eq 99) {
            $caps.width = 80
            Get-SwBanner -Capabilities $caps | Should -BeExactly $banner
            $caps.width = $columns
        }
        $progress = Format-SwProgress -Capabilities $caps -Message Checking -Percent 50 -Tick 2
        $sample = $banner + [Environment]::NewLine + $progress
        $expected = (Get-Content "$PSScriptRoot/golden/$tier-$columns.txt" -Encoding UTF8) -join [Environment]::NewLine
        $sample.Replace([string][char]27, '<ESC>') | Should -BeExactly $expected
    }

    It 'returns only numeric SGR parameters and respects disabled color' {
        foreach ($token in 'accent', 'ok', 'warn', 'error', 'dim', 'heading') {
            Get-SwStyle -Token $token -Depth none | Should -BeExactly ''
            foreach ($depth in '16', '256', 'truecolor') {
                Get-SwStyle -Token $token -Depth $depth | Should -Match '^\d+(;\d+)*$'
            }
        }
    }

    It 'prints one plain step without terminal animation when redirected' {
        $caps = @{ interactive = $false; width = 80; vt = $false; glyphs = 'unicode' }
        Format-SwProgress $caps "Checking`r`nDesktop" 150 5 | Should -BeExactly '100% Checking Desktop'
    }

    It 'fits narrow terminals and clamps incomplete progress' {
        $caps = @{ interactive = $true; width = 24; vt = $true; colorDepth = 'none'; glyphs = 'ascii' }
        Format-SwProgress $caps 'Checking Desktop' -1 4 | Should -BeExactly '| [------]   0% Checking'
        Format-SwProgress $caps 'Checking Desktop' 0 4 -Indeterminate | Should -BeExactly '| Checking Desktop'
        $caps.width = 9
        Get-SwBanner $caps | Should -BeExactly 'ShellWave'
        Format-SwProgress $caps 'Checking Desktop' 100 1 | Should -BeExactly '100% Chec'
    }
}
