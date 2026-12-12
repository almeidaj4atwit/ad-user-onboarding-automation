# AD User Onboarding Automation

A PowerShell script that automates new-employee onboarding in Active Directory:
account creation, OU placement, security group membership, and a home folder with
the correct NTFS permissions — one command (or one CSV) instead of a multi-step
manual checklist in Active Directory Users and Computers.

## Why this exists

Onboarding a new hire by hand means: open ADUC, create the account, remember which
OU it belongs in, remember which security groups that department needs, create a
home folder on the file server, and fix its permissions — repeated for every single
hire, with every step a chance to forget something (the most common miss being a
security group, which quietly breaks access to a shared drive until someone notices
and files a ticket). This script replaces that checklist with one repeatable,
auditable run.

## What it does

1. **Creates the AD user** (`New-ADUser`) with a randomly generated, complexity-compliant
   temporary password and "change password at next logon" set
2. **Places the account in the correct OU** based on department, via a config table at
   the top of the script
3. **Adds the account to the right security groups** for that department (e.g. VPN
   access for departments that need remote access)
4. **Provisions a home folder** on the file server and grants the new user Modify
   rights to it specifically, without touching inherited admin/backup rights
5. **Logs every action** (with timestamps) to a daily log file, and supports
   `-WhatIf` so the exact plan can be previewed before anything touches the directory
6. **Supports single-user or CSV bulk onboarding** — `sample-users.csv` shows the
   expected format for onboarding a batch of new hires at once

## Usage

```powershell
# Preview what onboarding one person would do, without changing anything
.\New-ADUserOnboarding.ps1 -FirstName Jane -LastName Doe -Department IT -Title "Help Desk Technician" -WhatIf

# Actually onboard one person
.\New-ADUserOnboarding.ps1 -FirstName Jane -LastName Doe -Department IT -Title "Help Desk Technician"

# Onboard a batch from a CSV
.\New-ADUserOnboarding.ps1 -CsvPath .\sample-users.csv
```

Requires the `ActiveDirectory` PowerShell module (part of RSAT) and an account with
delegated rights to create users in the target OUs.

## Configuration

Department → OU and security-group mappings live in the `$DepartmentConfig` hashtable
near the top of the script. Edit it to match your domain's real OU structure and
group names before running against a live environment — the values checked in here
(`contoso.local`, `OU=IT,OU=Employees,...`) are placeholders.

## A note on this repo

I originally built and ran this script against a home-lab Active Directory
environment (see my [home lab project](https://github.com/almeidaj4atwit)) and it's
what cut onboarding from roughly 15 minutes of manual steps down to under a minute.
The original file was lost, so what's here is a clean rewrite of the same design from
scratch — same approach, same feature set, written fresh rather than recovered from a
backup. It hasn't been re-run against a live domain controller since, so treat it as
a solid reference implementation to validate in your own lab before trusting it
against a production directory.
