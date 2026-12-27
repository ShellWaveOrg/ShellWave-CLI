function Test-SwManifestUri {
    param([string]$Url)
    $uri = $null
    return ($Url -cmatch '^https://[^/@?#\s\\]+(?:[/?#][^\s\\]*)?\z' -and
        [uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri) -and
        $uri.IsWellFormedOriginalString() -and !$uri.UserInfo -and $uri.Host)
}

function Assert-SwManifestObject {
    param($Value, [string[]]$Allowed)
    if ($Value -isnot [pscustomobject]) { throw 'Expected an object.' }
    foreach ($property in $Value.PSObject.Properties) {
        if ($property.Name -cnotin $Allowed) { throw 'Unknown property.' }
    }
}

function Assert-SwManifestEntry {
    param($Entry)
    Assert-SwManifestObject $Entry @('name','state','version','wingetId','url','sha256')
    $keys = @($Entry.PSObject.Properties.Name)
    if ($Entry.name -isnot [string] -or $Entry.name -cnotin 'desktop','connect' -or
        $Entry.state -isnot [string] -or $Entry.state -cnotin 'present','absent') {
        throw 'Invalid component.'
    }
    if ('version' -in $keys -and ($Entry.version -isnot [string] -or
        $Entry.version -cnotmatch '^[0-9]+(?:\.[0-9]+){1,3}\z')) { throw 'Invalid version.' }
    if ('wingetId' -in $keys -and ($Entry.wingetId -isnot [string] -or
        $Entry.wingetId -cnotmatch '^[a-zA-Z0-9_][a-zA-Z0-9_+-]*(?:\.[a-zA-Z0-9_+-]+)+\z')) { throw 'Invalid package ID.' }
    if ('url' -in $keys -or 'sha256' -in $keys) {
        if ('version' -notin $keys -or $Entry.sha256 -isnot [string] -or
            $Entry.sha256 -cnotmatch '^[a-fA-F0-9]{64}\z' -or $Entry.url -isnot [string] -or
            !(Test-SwManifestUri $Entry.url)) { throw 'Invalid download coordinates.' }
    }
}

function ConvertFrom-SwDocumentJson {
    param([string]$Text,[int]$MaxDepth=3,[switch]$AllowNull)
    $ErrorActionPreference = 'Stop'
    $Text = $Text.TrimEnd([char[]]" `t`r`n")
    # ConvertFrom-Json accepts extensions and silently collapses duplicate keys.
    # Manifests, profiles and workflows share this restricted grammar.
    # Decode property names before comparing, including Unicode escapes.
    $token = [regex]'\G[ \r\n\t]*(?<item>"(?:[^"\\\x00-\x1f]|\\(?:["\\/bfnrt]|u[0-9a-fA-F]{4}))*"|[{}\[\]:,]|true|false|null|1)'
    $stack = New-Object System.Collections.Stack
    $pos = 0
    $next = 'root'
    while ($pos -lt $Text.Length) {
        $match = $token.Match($Text, $pos)
        if (!$match.Success) { throw 'Invalid token.' }
        $pos += $match.Length
        $item = $match.Groups['item'].Value
        if ($next -eq 'root' -and $item -ne '{') { throw 'Expected object.' }
        if (($item -eq '}' -or $item -eq ']') -and $next -in 'first','end') {
            if ($stack.Pop().Close -ne $item) { throw 'Invalid closing delimiter.' }
            $next = 'end'
        } elseif ($next -eq 'end') {
            if ($item -ne ',' -or !$stack.Count) { throw 'Expected comma.' }
            $next = 'more'
        } elseif ($next -eq 'colon') {
            if ($item -ne ':') { throw 'Expected colon.' }
            $next = 'value'
        } elseif ($next -in 'first','more' -and $stack.Peek().Close -eq '}') {
            if (!$item.StartsWith('"')) { throw 'Expected property.' }
            $key = ConvertFrom-Json -InputObject $item -ErrorAction Stop
            $stack.Peek().Keys.Add($key, $true)
            $next = 'colon'
        } elseif ($item -in '{','[') {
            if ($stack.Count -ge $MaxDepth) { throw 'Too deeply nested.' }
            $close = if ($item -eq '{') { '}' } else { ']' }
            $stack.Push(@{ Close = $close; Keys = @{} })
            $next = 'first'
        } elseif ($item.StartsWith('"') -or $item -cin 'true','false','1' -or ($AllowNull -and $item -ceq 'null')) {
            $next = 'end'
        } else { throw 'Expected value.' }
    }
    if ($stack.Count -or $next -ne 'end') { throw 'Incomplete JSON.' }
    return ConvertFrom-Json -InputObject $Text -ErrorAction Stop
}

function Read-SwManifest {
    param([string]$Path)
    $ErrorActionPreference = 'Stop'
    try {
        $file = Get-Item -LiteralPath $Path -ErrorAction Stop
        $text = [IO.File]::ReadAllText($file.FullName, [Text.UTF8Encoding]::new($false,$true))
        $doc = ConvertFrom-SwDocumentJson -Text $text
        Assert-SwManifestObject $doc @('schemaVersion','components','settings')
        if (($doc.schemaVersion -isnot [int] -and $doc.schemaVersion -isnot [long]) -or
            $doc.schemaVersion -ne 1 -or $doc.components -isnot [array]) { throw 'Invalid manifest.' }
        $seen = @{}
        foreach ($entry in $doc.components) {
            Assert-SwManifestEntry $entry
            $seen.Add($entry.name,$true)
        }
        if ('settings' -in $doc.PSObject.Properties.Name) {
            Assert-SwManifestObject $doc.settings @('provider','logLevel','ascii','noColor')
            foreach ($option in $doc.settings.PSObject.Properties) {
                $valid = switch ($option.Name) {
                    provider { $option.Value -is [string] -and $option.Value -cin 'auto','winget','direct' }
                    logLevel { $option.Value -is [string] -and $option.Value -cin 'debug','info','warn','error' }
                    default { $option.Value -is [bool] }
                }
                if (!$valid) { throw 'Invalid setting.' }
            }
        }
        return $doc
    } catch { throw '2: Cannot read manifest. Check JSON, schemaVersion, components and settings.' }
}
