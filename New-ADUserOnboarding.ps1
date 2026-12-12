<#
.SYNOPSIS
    Automates new-hire onboarding in Active Directory: creates the user account,
    places it in the correct OU, adds it to the right security groups, and
    provisions a home folder with the correct NTFS permissions.

.DESCRIPTION
    Written to replace a manual onboarding checklist (create account in ADUC,
    figure out the right OU, remember which groups the department needs, create
    and share a home folder, fix permissions) with a single repeatable script.
    Supports onboarding one user at a time or a whole batch from a CSV, and
    supports -WhatIf so you can preview exactly what it would do before it
    touches the directory.

.PARAMETER CsvPath
    Path to a CSV of new hires to onboard in bulk. Expected columns: FirstName,
    LastName, Department, Title, Manager (optional). See sample-users.csv.

.PARAMETER FirstName
    First name for a single-user onboard (use instead of -CsvPath).

.PARAMETER LastName
    Last name for a single-user onboard.

.PARAMETER Department
    Department name. Must be a key in $DepartmentConfig (see config section
    below) so the script knows which OU and groups to use.

.PARAMETER Title
    Job title, stored on the AD user object.

.PARAMETER HomeDriveRoot
    UNC root under which each user's home folder is created, e.g.
    \\fileserver\Home$. Defaults to the value below if not supplied.

.EXAMPLE
    .\New-ADUserOnboarding.ps1 -FirstName Jane -LastName Doe -Department IT -Title "Help Desk Technician" -WhatIf

    Previews what onboarding Jane Doe would do without changing anything.

.EXAMPLE
    .\New-ADUserOnboarding.ps1 -CsvPath .\sample-users.csv

    Onboards every row in the CSV.

.NOTES
    Requires: RSAT / ActiveDirectory PowerShell module, run with an account
    that has delegated rights to create users in the target OUs.
    Author: Jaivon Almeida
#>

[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(ParameterSetName = 'Bulk', Mandatory = $true)]
    [ValidateScript({ Test-Path $_ })]
    [string]$CsvPath,

    [Parameter(ParameterSetName = 'Single', Mandatory = $true)]
    [string]$FirstName,

    [Parameter(ParameterSetName = 'Single', Mandatory = $true)]
    [string]$LastName,

    [Parameter(ParameterSetName = 'Single', Mandatory = $true)]
    [string]$Department,

    [Parameter(ParameterSetName = 'Single')]
    [string]$Title = '',

    [Parameter(ParameterSetName = 'Single')]
    [string]$Manager = '',

    [string]$HomeDriveRoot = '\\fileserver\Home$',

    [string]$UpnSuffix = 'contoso.local',

    [string]$LogPath = ".\onboarding-$(Get-Date -Format 'yyyy-MM-dd').log"
)

Import-Module ActiveDirectory -ErrorAction Stop

# ---------------------------------------------------------------------------
# Department -> OU / security group mapping.
# Edit this table to match your domain's actual OU structure and group names.
# ---------------------------------------------------------------------------
$DepartmentConfig = @{
    'IT'      = @{ OU = 'OU=IT,OU=Employees,DC=contoso,DC=local';      Groups = @('SG-IT-All', 'SG-VPN-Users') }
    'HR'      = @{ OU = 'OU=HR,OU=Employees,DC=contoso,DC=local';      Groups = @('SG-HR-All') }
    'Finance' = @{ OU = 'OU=Finance,OU=Employees,DC=contoso,DC=local'; Groups = @('SG-Finance-All', 'SG-VPN-Users') }
    'Sales'   = @{ OU = 'OU=Sales,OU=Employees,DC=contoso,DC=local';   Groups = @('SG-Sales-All') }
}

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = "[{0}] [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Add-Content -Path $LogPath -Value $line
    switch ($Level) {
        'ERROR' { Write-Host $line -ForegroundColor Red }
        'WARN'  { Write-Host $line -ForegroundColor Yellow }
        default { Write-Host $line }
    }
}

function New-OnboardingPassword {
    # Random 16-character password guaranteed to satisfy complexity requirements
    # (upper, lower, digit, symbol). Shown once to the console so it can be
    # handed to the new hire; never logged to file.
    $upper  = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZ'
    $lower  = [char[]]'abcdefghijkmnpqrstuvwxyz'
    $digit  = [char[]]'23456789'
    $symbol = [char[]]'!@#$%^&*'
    $all    = $upper + $lower + $digit + $symbol

    $required = @(
        $upper  | Get-Random
        $lower  | Get-Random
        $digit  | Get-Random
        $symbol | Get-Random
    )
    $rest = 1..12 | ForEach-Object { $all | Get-Random }
    -join ((($required + $rest) | Sort-Object { Get-Random }))
}

function New-OnboardedUser {
    param(
        [Parameter(Mandatory)] [string]$FirstName,
        [Parameter(Mandatory)] [string]$LastName,
        [Parameter(Mandatory)] [string]$Department,
        [string]$Title = '',
        [string]$Manager = ''
    )

    if (-not $DepartmentConfig.ContainsKey($Department)) {
        Write-Log "Unknown department '$Department' for $FirstName $LastName — skipping. Add it to `$DepartmentConfig first." 'ERROR'
        return
    }
    $config = $DepartmentConfig[$Department]

    $samAccountName = ('{0}{1}' -f $FirstName.Substring(0,1), $LastName).ToLower()
    $samAccountName = $samAccountName.Substring(0, [Math]::Min(20, $samAccountName.Length))
    $upn = "$samAccountName@$UpnSuffix"
    $displayName = "$FirstName $LastName"
    $homePath = Join-Path $HomeDriveRoot $samAccountName

    if (Get-ADUser -Filter "SamAccountName -eq '$samAccountName'" -ErrorAction SilentlyContinue) {
        Write-Log "$samAccountName already exists in AD — skipping account creation, will still verify group membership and home folder." 'WARN'
    }
    else {
        $plainPassword = New-OnboardingPassword
        $securePassword = ConvertTo-SecureString $plainPassword -AsPlainText -Force

        if ($PSCmdlet.ShouldProcess($samAccountName, "Create AD user in $($config.OU)")) {
            New-ADUser -Name $displayName `
                -GivenName $FirstName `
                -Surname $LastName `
                -SamAccountName $samAccountName `
                -UserPrincipalName $upn `
                -Path $config.OU `
                -Title $Title `
                -Manager $Manager `
                -AccountPassword $securePassword `
                -ChangePasswordAtLogon $true `
                -Enabled $true `
                -HomeDirectory $homePath `
                -HomeDrive 'H:'

            Write-Log "Created $samAccountName in $($config.OU)"
            Write-Host "Temporary password for ${samAccountName}: $plainPassword" -ForegroundColor Cyan
        }
    }

    foreach ($group in $config.Groups) {
        if ($PSCmdlet.ShouldProcess($samAccountName, "Add to group $group")) {
            try {
                Add-ADGroupMember -Identity $group -Members $samAccountName -ErrorAction Stop
                Write-Log "Added $samAccountName to $group"
            }
            catch {
                Write-Log "Could not add $samAccountName to $group`: $($_.Exception.Message)" 'ERROR'
            }
        }
    }

    if ($PSCmdlet.ShouldProcess($homePath, "Create home folder and set NTFS permissions")) {
        try {
            if (-not (Test-Path $homePath)) {
                New-Item -ItemType Directory -Path $homePath -Force | Out-Null
            }
            # Grant the user Modify rights to their own home folder only,
            # leaving inherited admin/backup-operator rights intact.
            $acl = Get-Acl $homePath
            $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                "$UpnSuffix\$samAccountName", 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow'
            )
            $acl.AddAccessRule($rule)
            Set-Acl -Path $homePath -AclObject $acl
            Write-Log "Provisioned home folder $homePath with Modify rights for $samAccountName"
        }
        catch {
            Write-Log "Failed to provision home folder for ${samAccountName}: $($_.Exception.Message)" 'ERROR'
        }
    }

    [PSCustomObject]@{
        SamAccountName = $samAccountName
        DisplayName    = $displayName
        Department     = $Department
        OU             = $config.OU
        Groups         = $config.Groups -join ', '
        HomeFolder     = $homePath
    }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
$results = @()

if ($PSCmdlet.ParameterSetName -eq 'Bulk') {
    $rows = Import-Csv -Path $CsvPath
    Write-Log "Starting bulk onboarding of $($rows.Count) user(s) from $CsvPath"
    foreach ($row in $rows) {
        $results += New-OnboardedUser -FirstName $row.FirstName -LastName $row.LastName `
            -Department $row.Department -Title $row.Title -Manager $row.Manager
    }
}
else {
    $results += New-OnboardedUser -FirstName $FirstName -LastName $LastName `
        -Department $Department -Title $Title -Manager $Manager
}

Write-Log "Onboarding run complete. $($results.Count) account(s) processed."
$results | Format-Table -AutoSize
