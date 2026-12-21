BeforeAll {
    . "$PSScriptRoot/../src/Render.ps1"
    . "$PSScriptRoot/../src/Theme.ps1"
}

Describe 'ShellWave theme' {
    It 'matches the <tier> banner and progress at <columns> columns' -ForEach @(
        foreach ($tier in 'unicode', 'box', 'ascii') {
            foreach ($columns in 75, 76) {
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
        # Artwork appears once it fits. Narrower terminals get one compact line.
        $lines.Count | Should -Be @{ 75 = 1; 76 = 4 }[$columns]
        foreach ($line in $lines) { $line.Length | Should -BeLessOrEqual $columns }
        if ($tier -eq 'ascii') { $plain | Should -Not -Match '[^\x00-\x7f]' }
        $progress = Format-SwProgress -Capabilities $caps -Message Checking -Percent 50 -Tick 2
        $sample = $banner + [Environment]::NewLine + $progress
        $expected = (Get-Content "$PSScriptRoot/golden/$tier-$columns.txt" -Encoding UTF8) -join [Environment]::NewLine
        $sample.Replace([string][char]27, '<ESC>') | Should -BeExactly $expected
    }

    It 'returns only numeric SGR parameters and respects disabled color' {
        foreach ($token in 'accent', 'ok', 'warn', 'error', 'dim', 'heading', 'tide', 'line', 'text') {
            Get-SwStyle -Token $token -Depth none | Should -BeExactly ''
            foreach ($depth in '16', '256', 'truecolor') {
                foreach ($theme in 'dark', 'light') {
                    Get-SwStyle -Token $token -Depth $depth -Theme $theme | Should -Match '^\d+(;\d+)*$'
                    Get-SwStyle -Token $token -Depth $depth -Theme $theme -Selected | Should -Match '^\d+(;\d+)*;(48;.+|46)$'
                }
            }
        }
    }

    It 'swims the <size> nautilus in without moving the layout and ends on the still logo' -ForEach @(
        @{ size='small'; width=76; height=24; rows=4 }
        @{ size='large'; width=82; height=26; rows=6 }
    ) {
        foreach ($tier in 'unicode','ascii') {
            $caps = @{ glyphs=$tier; width=$width; height=$height; colorDepth='truecolor'; vt=$true }
            $still = Get-SwBanner $caps
            $seen = @{}
            for ($time = 0; $time -lt 1800; $time += 90) {
                $frame = Get-SwBanner $caps -Elapsed $time
                $seen[$frame] = $true
                $lines = ($frame -replace '\x1b\[[0-9;]+m','') -split '\r?\n'
                $lines.Count | Should -Be $rows
                foreach ($line in $lines) { $line.Length | Should -BeLessOrEqual $width }
            }
            $seen.Count | Should -BeGreaterThan 12
            # It enters from the left and the wave raises the name ahead of it.
            $early = ((Get-SwBanner $caps -Elapsed 450) -replace '\x1b\[[0-9;]+m','') -split '\r?\n'
            ($early | ForEach-Object { $_.TrimEnd().Length } | Measure-Object -Maximum).Maximum | Should -BeIn (20..40)
            @($early | Where-Object { $_ -match '^\S' }).Count | Should -BeGreaterThan 0
            Get-SwBanner $caps -Elapsed 1800 | Should -BeExactly $still
            Get-SwBanner $caps | Should -BeExactly $still
        }
        # Without color the same pixels remain, so the nautilus stays legible.
        $caps.glyphs = 'unicode'
        $color = (Get-SwBanner $caps) -replace '\x1b\[[0-9;]+m',''
        $caps.colorDepth = 'none'
        (Get-SwBanner $caps).Length | Should -Be $color.Length
        Get-SwBanner $caps | Should -Not -Match '\x1b'
    }

    It 'paints a two-color cell at every color depth' {
        Get-SwStyle -Token heading -Behind tide -Depth truecolor | Should -Be '1;38;2;152;249;223;48;2;70;222;202'
        Get-SwStyle -Token heading -Behind accent -Depth '256' | Should -Be '1;38;5;122;48;5;75'
        Get-SwStyle -Token tide -Behind accent -Depth '16' | Should -Be '96;104'
        Get-SwStyle -Token tide -Behind heading -Depth '16' -Theme light | Should -Be '36;46'
    }

    It 'prints one plain step without terminal animation when redirected' {
        $caps = @{ interactive = $false; width = 80; vt = $false; glyphs = 'unicode' }
        Format-SwProgress $caps "Checking`r`nDesktop" 150 5 | Should -BeExactly '100% Checking Desktop'
    }

    It 'fits narrow terminals and clamps incomplete progress' {
        $caps = @{ interactive = $true; width = 24; vt = $true; colorDepth = 'none'; glyphs = 'ascii' }
        Format-SwProgress $caps 'Checking Desktop' -1 4 | Should -BeExactly '| ------   0% Checking D'
        Format-SwProgress $caps 'Checking Desktop' 0 4 -Indeterminate | Should -BeExactly '| Checking Desktop'
        $caps.width = 9
        Get-SwBanner $caps | Should -BeExactly 'ShellWave'
        Get-SwBanner $caps -Elapsed 300 | Should -BeExactly 'ShellWave'
        Format-SwProgress $caps 'Checking Desktop' 100 1 | Should -BeExactly '100% Chec'
    }
}
