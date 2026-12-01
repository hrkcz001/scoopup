@{
    RootModule = 'ScoopUP.psm1'
    ModuleVersion = '0.1.0'
    GUID = '8e1ac971-7c03-47ec-81a8-e592b67ba8ad'
    Author = 'Hermes'
    Copyright = '(c) 2026 Andrej Morozov'
    Description = 'Scoop bundle manager with bounded parallel cache prefetch.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @('Invoke-ScoopUP')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
    PrivateData = @{ PSData = @{
        Tags = @('Scoop', 'Bundles', 'Windows')
        LicenseUri = 'https://github.com/hrkcz001/scoopup/blob/main/LICENSE'
        ProjectUri = 'https://github.com/hrkcz001/scoopup'
    } }
}
