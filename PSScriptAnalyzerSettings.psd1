@{
    Severity = @('Error', 'Warning', 'Information', 'ParseError')
    Rules = @{
        PSUseCompatibleSyntax = @{
            Enable = $true
            TargetVersions = @('5.1', '7.4')
        }
        PSUseCompatibleCommands = @{
            Enable = $true
            # Invoke-Analysis resolves absolute paths so it also works outside the checkout.
            TargetProfiles = @(
                '.\.tools\profiles\win-48_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework.json'
                '.\.tools\profiles\windows_7.4.0.json'
            )
        }
    }
}
