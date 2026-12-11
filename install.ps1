# Equity Hammer - universal Windows entry point (PowerShell).
#
# One command for a Windows client, pasted into PowerShell:
#
#   irm https://install.10ofyou.ai/install.ps1 | iex
#
# What it does:
#   1. Checks whether WSL is installed with at least one Linux distro.
#   2. If NOT: offers to run 'wsl --install' (needs admin + a reboot), then
#      tells the user to reboot, finish the Ubuntu user setup, and paste the
#      same line again.
#   3. If YES: hands off into the distro and runs the universal install.sh,
#      which detects Linux and launches the Jarvis WSL bootstrap.
#
# A bash script cannot detect that it is being pasted into PowerShell, so this
# small shim is the Windows-side front door. Everything after WSL is ready runs
# through the same install.sh that Mac and WSL users hit directly.

# Forgiving on purpose: an error is reported (and can be sent to the team),
# then the script carries on where it safely can. See Invoke-Main at the end.
$ErrorActionPreference = 'Continue'

# Our own site first (caching off, so a fix is live at once); GitHub's copy,
# cached for up to 5 minutes, is the fallback.
$EntryUrl = 'https://install.10ofyou.ai/install.sh'
$EntryAlt = 'https://raw.githubusercontent.com/equityhammer/install/main/install.sh'
# Stamped with the date and commit when the site is deployed.
$Build = 'github'

function Write-EH   { param($m) Write-Host "[10ofYou] $m" -ForegroundColor DarkYellow }
function Write-Ok   { param($m) Write-Host "[10ofYou] $m" -ForegroundColor Green }
function Write-Warn { param($m) Write-Host "[10ofYou] $m" -ForegroundColor Yellow }
function Write-Err  { param($m) Write-Host "[10ofYou] $m" -ForegroundColor Red }

# --- Feedback: type 1 or 0 at any question to send a note to the 10ofYou team ---
# Same service and token as the Mac/WSL installer (https://install.10ofyou.ai).
# The token is saved in %USERPROFILE%\.10ofyou\install-token; the WSL side
# reads it from there, so a Windows machine only connects once.
$FeedbackUrl = 'https://install.10ofyou.ai'
$StateDir    = Join-Path $env:USERPROFILE '.10ofyou'
$TokenFile   = Join-Path $StateDir 'install-token'
$LogFile     = Join-Path $StateDir 'install.log'
$QueueDir    = Join-Path $StateDir 'feedback-queue'
$Script:Step   = 'start'
$Script:Errors = 0
New-Item -ItemType Directory -Force -Path $StateDir, $QueueDir | Out-Null
Add-Content -Path $LogFile -Value "`n=== install run $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), Windows $([Environment]::OSVersion.Version) ==="

function Write-Log { param($m) Add-Content -Path $LogFile -Value "$(Get-Date -Format 'HH:mm:ss')  [$Script:Step]  $m" }

function Get-FeedbackToken {
    if ((Test-Path $TokenFile) -and (Get-Content $TokenFile -Raw).Trim()) { return (Get-Content $TokenFile -Raw).Trim() }
    Write-EH ""
    Write-EH "To send this to the 10ofYou team I need a one-time code. A 10ofYou"
    Write-EH "team member reads you a 6-digit code from the team authenticator."
    Write-EH "You only do this once on this machine. Press Enter to skip; your"
    Write-EH "note is saved and sent later."
    $label = Read-Host "[10ofYou] Your name or company (so the team knows who this is)"
    if (-not $label) { $label = 'unknown' }
    $label = "$label / $env:COMPUTERNAME"
    for ($i = 0; $i -lt 3; $i++) {
        $code = (Read-Host "[10ofYou] 6-digit code (Enter to skip)") -replace '\s', ''
        if (-not $code) { return $null }
        try {
            $r = Invoke-RestMethod -Method Post -Uri "$FeedbackUrl/api/token" -ContentType 'application/json' `
                -Body (@{ code = $code; label = $label; host = $env:COMPUTERNAME } | ConvertTo-Json) -TimeoutSec 20
            if ($r.token) {
                Set-Content -Path $TokenFile -Value $r.token -NoNewline
                Write-Ok "Connected. This machine can now send feedback to the 10ofYou team."
                Send-Queued
                return $r.token
            }
        } catch {
            $msg = $_.ErrorDetails.Message
            try { $msg = ($msg | ConvertFrom-Json).error } catch { }
            if (-not $msg) { $msg = $_.Exception.Message }
            Write-Warn $msg
        }
    }
    Write-Warn "No luck with the code. Your note is saved and will be sent next time."
    return $null
}

function Send-Body {
    param($Body)
    if (-not (Test-Path $TokenFile)) { return $false }
    $tok = (Get-Content $TokenFile -Raw).Trim()
    try {
        Invoke-RestMethod -Method Post -Uri "$FeedbackUrl/api/feedback" -ContentType 'application/json' `
            -Headers @{ Authorization = "Bearer $tok" } -Body $Body -TimeoutSec 20 | Out-Null
        return $true
    } catch { return $false }
}

function Send-Queued {
    $n = 0
    foreach ($f in (Get-ChildItem -Path $QueueDir -Filter *.json -ErrorAction SilentlyContinue)) {
        if (Send-Body (Get-Content $f.FullName -Raw)) { Remove-Item $f.FullName; $n++ } else { break }
    }
    if ($n -gt 0) { Write-Ok "Sent $n saved note(s) to the team." }
}

function Send-Feedback {
    param($Kind, $Message, $Context = '')
    $body = @{
        kind = $Kind; message = $Message; step = $Script:Step
        os = "Windows $([Environment]::OSVersion.Version)"; host = $env:COMPUTERNAME
        version = $Build; context = $Context
    } | ConvertTo-Json
    if (Send-Body $body) { return $true }
    Set-Content -Path (Join-Path $QueueDir ("{0}-{1}.json" -f (Get-Date -Format 'yyyyMMddHHmmss'), (Get-Random))) -Value $body
    return $false
}

function Invoke-FeedbackPrompt {
    Write-EH ""
    Write-EH "Feedback for the 10ofYou team: a problem, a question, or something"
    Write-EH "confusing. I will include the step you are on and the last lines of"
    Write-EH "the install log, nothing else."
    Write-EH "Type or paste as much as you like. Press Enter 3 times in a row to send."
    Write-EH "(Press Enter 3 times before typing anything to cancel.)"
    $lines = @(); $blanks = 0
    while ($true) {
        $l = [Console]::ReadLine()
        if ($null -eq $l) { break }
        if ($l -eq '') {
            $blanks++
            if ($blanks -ge 3) { break }
            continue
        }
        if ($lines.Count -gt 0) { for ($b = 0; $b -lt $blanks; $b++) { $lines += '' } }
        $lines += $l
        $blanks = 0
    }
    $msg = $lines -join "`n"
    if (-not $msg) { Write-EH "Cancelled."; return }
    Write-Log "feedback: $msg"
    if (-not (Test-Path $TokenFile)) { Get-FeedbackToken | Out-Null }
    $ctx = (Get-Content $LogFile -Tail 30 -ErrorAction SilentlyContinue) -join "`n"
    if (Send-Feedback 'feedback' $msg $ctx) { Write-Ok "Sent. Thank you; the team will see it shortly." }
    else { Write-Warn "Saved on this machine; it will be sent once it can be." }
    Write-EH "Back to where we were."
}

# Read-Answer: Read-Host, except 1 or 0 opens feedback and asks again.
function Read-Answer {
    param($Prompt)
    while ($true) {
        $a = Read-Host "[10ofYou] $Prompt  (1 = feedback)"
        if ($a -eq '1' -or $a -eq '0') { Invoke-FeedbackPrompt; continue }
        return $a
    }
}

function Report-Error {
    param($What, $Detail)
    $Script:Errors++
    Write-Log "ERROR: $What :: $Detail"
    Write-Warn "Something went wrong ($What). I noted it."
    Write-Warn "  $Detail"
    if (Test-Path $TokenFile) {
        Send-Feedback 'error' "Windows step '$Script:Step' failed: $What" $Detail | Out-Null
        Write-EH "The 10ofYou team has been sent the details."
    } else {
        Write-EH "Type 1 at the next question to send it to the 10ofYou team."
    }
}

function Invoke-WslInstall {
    param($Prompt)
    $ans = Read-Answer "$Prompt (Y/n)"
    if ($ans -eq '' -or $ans -match '^[Yy]') {
        Write-EH "Launching 'wsl --install' in an elevated window..."
        # Only the WSL platform here. Ubuntu is installed afterwards in the user's own
        # window, so it is set up for this user and not for the admin account that
        # approved the prompt (that mismatch is what causes ERROR_ALREADY_EXISTS).
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList '-NoExit','-Command','wsl --install --no-distribution; if ($LASTEXITCODE -ne 0) { wsl --install }'
        Write-EH ""
        Write-EH "Next steps, in order:"
        Write-EH "  1. Approve the User Account Control (UAC) prompt."
        Write-EH "  2. Let the install finish, then REBOOT when it asks."
        Write-EH "  3. After the reboot, sign in as yourself (not the admin account),"
        Write-EH "     open PowerShell and paste the SAME line again. It installs"
        Write-EH "     Ubuntu for you and asks you to pick a username and password."
        Write-EH ""
        Write-EH "If that new window shows an error instead (for example 'already exists'),"
        Write-EH "type 1 here to send it to the 10ofYou team, then close this window."
        Read-Answer "Press Enter when you have read this" | Out-Null
    } else {
        Write-EH "No problem. Install WSL yourself later with:  wsl --install"
        Write-EH "Then re-run this line."
    }
}

function Initialize-WindowsExtras {
    # Nudge the client toward the modern shell: Windows Terminal + PowerShell 7.
    # Detect both; offer to install whatever is missing via winget. Non-fatal.
    $hasWT   = [bool](Get-Command wt.exe   -ErrorAction SilentlyContinue)
    $hasPwsh = [bool](Get-Command pwsh.exe -ErrorAction SilentlyContinue)

    if ($hasWT)   { Write-Ok   "Windows Terminal is installed." }
    else          { Write-Warn "Windows Terminal is not installed." }
    if ($hasPwsh) { Write-Ok   "PowerShell 7 is installed." }
    else          { Write-Warn "PowerShell 7 (pwsh) is not installed. You are on $($PSVersionTable.PSVersion)." }

    if ($hasWT -and $hasPwsh) { return }

    $hasWinget = [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
    if (-not $hasWinget) {
        Write-EH "winget is not available, so I cannot auto-install. Install manually:"
        if (-not $hasWT)   { Write-EH "  Windows Terminal: https://aka.ms/terminal (or the Microsoft Store)" }
        if (-not $hasPwsh) { Write-EH "  PowerShell 7 (MSI): https://github.com/PowerShell/PowerShell/releases/latest" }
        return
    }

    $ans = Read-Answer "Install the missing tool(s) now via winget? (Y/n)"
    if (-not ($ans -eq '' -or $ans -match '^[Yy]')) {
        Write-EH "Skipping. You can install them later."
        return
    }

    if (-not $hasWT) {
        Write-EH "Installing Windows Terminal..."
        winget install --id Microsoft.WindowsTerminal -e --source winget --accept-package-agreements --accept-source-agreements
    }
    if (-not $hasPwsh) {
        # Microsoft.PowerShell is the MSI build (stable path), NOT the Store/MSIX
        # package - deliberately, since MSIX breaks scheduled tasks and sshd.
        Write-EH "Installing PowerShell 7 (MSI build)..."
        winget install --id Microsoft.PowerShell -e --source winget --accept-package-agreements --accept-source-agreements
    }
    Write-EH "If a tool was just installed, reopen your terminal (ideally Windows Terminal running pwsh) before continuing."
}

# Yes/no with the 1/0 feedback hook. Enter means yes.
function Confirm-Step {
    param($Prompt)
    $a = Read-Answer "$Prompt (Y/n)"
    return ($a -eq '' -or $a -match '^[Yy]')
}

# --- Windows-side preparation, run once WSL works and before the hand-off ---
# Each step explains itself and asks first; a failure is reported, never fatal.

# Add "key=value" under [wsl2] in %USERPROFILE%\.wslconfig unless the key is
# already set (someone's own choice is left alone). Returns $true if it wrote.
function Add-WslConfigValue {
    param($Key, $Value)
    $cfg = Join-Path $env:USERPROFILE '.wslconfig'
    $text = if (Test-Path $cfg) { Get-Content $cfg -Raw } else { '' }
    if ($null -eq $text) { $text = '' }
    if ($text -match "(?im)^\s*$Key\s*=") { return $false }
    if ($text -match '(?im)^\s*\[wsl2\]\s*$') {
        $text = [regex]::Replace($text, '(?im)^(\s*\[wsl2\]\s*)$', "`$1`r`n$Key=$Value", 1)
    } else {
        $text = $text.TrimEnd() + "`r`n`r`n[wsl2]`r`n$Key=$Value`r`n"
    }
    Set-Content -Path $cfg -Value $text.TrimStart() -NoNewline
    return $true
}

function Test-CompanyManaged {
    $s = (& dsregcmd.exe /status 2>$null) -join "`n"
    return ($s -match 'AzureAdJoined\s*:\s*YES' -or $s -match 'DomainJoined\s*:\s*YES')
}

function Show-CompanyChecklist {
    $Script:Step = "company-managed PC check"
    if (-not (Test-CompanyManaged)) { return }
    Write-EH ""
    Write-EH "This PC is managed by a company directory (Microsoft Entra ID or Active"
    Write-EH "Directory). Setups like this go much faster when IT has covered these first:"
    Write-EH "  1. A local admin sign-in for the install. At the Windows admin prompt,"
    Write-EH "     type it as .\adminname (dot, backslash, then the name)."
    Write-EH "  2. Permission to install WSL and the Virtual Machine Platform."
    Write-EH "  3. Outbound access to Anthropic, GitHub, Tailscale and Google."
    Write-EH "  4. Whether IT policy turns on Windows' own SSH server (we use port 2222,"
    Write-EH "     so it will not clash, but it is good to know)."
    Write-EH "  5. If the agent's Tailscale account signs in with Microsoft, admin"
    Write-EH "     consent for the Tailscale app in Entra ID."
    Write-EH "  6. For the startup task later on: if the agent's account is a standard"
    Write-EH "     user, the 'Log on as a batch job' right for that account."
    Write-EH "Details: https://install.10ofyou.ai/windows/"
    Read-Answer "Press Enter to carry on (type 1 if you want to tell us something)" | Out-Null
}

function Initialize-SshKey {
    $Script:Step = "Windows SSH key"
    $sshDir = Join-Path $env:USERPROFILE '.ssh'
    $key = Join-Path $sshDir 'id_ed25519'
    if (-not (Test-Path "$key.pub")) {
        if (-not (Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue)) {
            Write-Warn "ssh-keygen is not on this PC (Windows' OpenSSH client), so I cannot make a key."
            Write-Warn "You can still log in to Ubuntu with its password; Claude Doctor can set up a key later."
            return
        }
        Write-EH ""
        Write-EH "SSH key: a pair of files that lets this PC log in to Ubuntu without a"
        Write-EH "password. The private half never leaves this PC ($key)."
        if (-not (Confirm-Step "Create an SSH key for this Windows user?")) { return }
        New-Item -ItemType Directory -Force -Path $sshDir | Out-Null
        & cmd.exe /c "ssh-keygen -q -t ed25519 -N `"`" -C `"$env:USERNAME@$env:COMPUTERNAME`" -f `"$key`""
        if (-not (Test-Path "$key.pub")) { Report-Error "could not create an SSH key" "ssh-keygen did not write $key.pub"; return }
        Write-Ok "SSH key created."
    } else {
        Write-Ok "This Windows user already has an SSH key; Ubuntu will trust it."
    }
    $env:EH_WIN_PUBKEY = (Get-Content "$key.pub" -Raw).Trim()
    $env:WSLENV = if ($env:WSLENV) { "$($env:WSLENV):EH_WIN_PUBKEY" } else { 'EH_WIN_PUBKEY' }
}

function Register-WslStartupTask {
    $Script:Step = "keep WSL running after a restart"
    $taskName = '10ofYou keep WSL running'
    $distro = (& wsl.exe -e sh -c 'printf %s "$WSL_DISTRO_NAME"' 2>$null)
    if (-not $distro) { $distro = 'Ubuntu' }
    if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
        Write-Ok "The startup task '$taskName' is already set up."
    } else {
        Write-EH ""
        Write-EH "Keep Ubuntu running after a restart: SSH and Tailscale live inside Ubuntu,"
        Write-EH "and Windows only starts Ubuntu when someone opens it. A scheduled task"
        Write-EH "named '$taskName' will start it at boot, even when nobody is signed in,"
        Write-EH "so the agent can be reached after a power cut or a Windows update."
        Write-EH "It needs an administrator to approve once (a Windows prompt)."
        if (Confirm-Step "Set up the startup task?") {
            $user = "$env:USERDOMAIN\$env:USERNAME"
            $inner = @"
`$a = New-ScheduledTaskAction -Execute 'wsl.exe' -Argument '-d $distro -u root -e sleep infinity'
`$t = New-ScheduledTaskTrigger -AtStartup
`$p = New-ScheduledTaskPrincipal -UserId '$user' -LogonType S4U -RunLevel Limited
`$s = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
Register-ScheduledTask -TaskName '$taskName' -Action `$a -Trigger `$t -Principal `$p -Settings `$s -Force | Out-Null
"@
            $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($inner))
            try {
                Start-Process -FilePath 'powershell.exe' -Verb RunAs -Wait -ArgumentList '-NoProfile','-EncodedCommand',$enc
            } catch {
                Report-Error "the startup task was not created" $_.Exception.Message
            }
            if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
                Write-Ok "Startup task created. Test it once: restart, do not sign in, and SSH in from another device."
            } else {
                Write-Warn "The startup task is not there (the admin prompt may have been declined)."
                Write-Warn "Paste the install line again later to retry, or ask IT to create it."
            }
        }
    }
    # Stop WSL shutting its virtual machine down when idle. Takes effect after the next restart.
    $cfg = Join-Path $env:USERPROFILE '.wslconfig'
    $text = if (Test-Path $cfg) { Get-Content $cfg -Raw } else { '' }
    if ($text -notmatch '(?im)^\s*vmIdleTimeout\s*=') {
        if ($text -match '(?im)^\s*\[wsl2\]\s*$') {
            $text = [regex]::Replace($text, '(?im)^(\s*\[wsl2\]\s*)$', "`$1`r`nvmIdleTimeout=-1", 1)
        } else {
            $text = $text.TrimEnd() + "`r`n`r`n[wsl2]`r`nvmIdleTimeout=-1`r`n"
        }
        Set-Content -Path $cfg -Value $text.TrimStart() -NoNewline
        Write-Ok "WSL will no longer shut down when idle (after the next restart)."
    }
}

function Install-ChromeRemoteDesktop {
    $Script:Step = "Chrome Remote Desktop"
    if (Get-Service -Name chromoting -ErrorAction SilentlyContinue) {
        Write-Ok "Chrome Remote Desktop is already installed on this PC."
        return
    }
    Write-EH ""
    Write-EH "Chrome Remote Desktop lets the team see this PC's screen from anywhere,"
    Write-EH "for the times SSH is down. It is protected by the agent's own Google"
    Write-EH "account and a PIN. Use the agent's Google account, not a personal one."
    if (-not (Confirm-Step "Install Chrome and Chrome Remote Desktop now?")) { return }
    if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
        foreach ($id in 'Google.Chrome', 'Google.ChromeRemoteDesktopHost') {
            winget install --id $id -e --source winget --accept-package-agreements --accept-source-agreements
            if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
                Report-Error "winget could not install $id (exit $LASTEXITCODE)" "On a company PC this is often error 2503: install it from an administrator account, or ask IT to deploy it."
            }
        }
    } else {
        Write-Warn "winget is not available; the page below has a download button instead."
    }
    Start-Process 'https://remotedesktop.google.com/access'
    Write-EH "In the page that just opened:"
    Write-EH "  1. Sign in with the agent's Google account."
    Write-EH "  2. Under 'Remote Access', click Turn on (download the host if it asks)."
    Write-EH "  3. Name this computer, then choose a PIN of at least 6 digits."
    Read-Answer "Press Enter when the computer shows as Online" | Out-Null
}

function Invoke-Main {
    Write-EH "10ofYou.ai installer (Windows), version $Build"
        Write-EH "Type 1 at any question to send feedback or a problem to the 10ofYou team."
    Initialize-WindowsExtras

    $Script:Step = "check WSL"
    # --- Is the wsl command even present? ---
    $wsl = Get-Command wsl.exe -ErrorAction SilentlyContinue
    if (-not $wsl) {
        Write-Warn "WSL is not available on this machine yet."
        Invoke-WslInstall "Install WSL now? Requires administrator rights and a reboot."
        return
    }

    # --- WSL command exists; is a real Linux distro installed and runnable? ---
    # Don't parse `wsl -l -q` for the name: wsl.exe emits UTF-16LE and PowerShell
    # mangles it (e.g. "Ubuntu" -> "U"). Instead, just try to run a trivial command
    # in the DEFAULT distro and check the exit code. No text parsing, nothing to
    # truncate. The handoff below also uses the default distro (no -d), so a bad
    # name can never break it.
    function Test-DefaultDistro {
        & wsl.exe -e true 2>$null | Out-Null
        return ($LASTEXITCODE -eq 0)
    }

    # Names of the installed distros. WSL_UTF8=1 makes newer wsl.exe emit UTF-8;
    # stripping NULs covers older builds that still emit UTF-16LE. Only used to
    # tell "nothing installed" apart from "installed but not usable yet", never
    # to pick the handoff target.
    function Get-WslDistros {
        $env:WSL_UTF8 = '1'
        $raw = & wsl.exe -l -q 2>$null
        Remove-Item Env:WSL_UTF8 -ErrorAction SilentlyContinue
        if (-not $raw) { return @() }
        # Distro names have no spaces; anything with spaces is wsl.exe talking
        # ("...has no installed distributions..."), not a distro.
        return @($raw | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ -ne '' -and $_ -notmatch '\s' })
    }

    $hasDistro = Test-DefaultDistro

    if (-not $hasDistro) {
        $distros = Get-WslDistros
        if ($distros.Count -eq 0) {
            Write-Warn "WSL is present but Ubuntu is not installed for this Windows user yet."
            if (-not (Confirm-Step "Install Ubuntu now? It downloads about 1 GB")) {
                Write-EH "No problem. Paste the same line again when you are ready."
                return
            }
            $Script:Step = "install Ubuntu"
            Write-EH "Installing Ubuntu (this window, no admin needed)..."
            $env:WSL_UTF8 = '1'
            $out = (& wsl.exe --install -d Ubuntu --no-launch 2>&1 | Out-String) -replace "`0", ''
            $code = $LASTEXITCODE
            Remove-Item Env:WSL_UTF8 -ErrorAction SilentlyContinue
            Write-Log "wsl --install -d Ubuntu --no-launch: exit $code :: $out"
            if ($out -match 'ALREADY_EXISTS|already exists') {
                Write-Ok "Ubuntu is already on this PC; finishing its setup instead."
            } elseif ($code -ne 0) {
                Write-Host $out
                if ($out -match '(?i)reboot|restart') {
                    Write-Warn "Windows needs a restart first. Restart, then paste the same line again."
                } else {
                    Report-Error "Ubuntu did not install (exit $code)" $out
                }
                return
            } else {
                Write-Ok "Ubuntu downloaded."
            }
            $distros = @('Ubuntu')
        }

        # A distro exists, so 'wsl --install' would fail with ERROR_ALREADY_EXISTS.
        # Usual causes: no default set, or first-run user setup never finished.
        Write-Warn "WSL has a Linux distro installed ($($distros -join ', ')), but it did not start."
        $target = if ($distros -contains 'Ubuntu') { 'Ubuntu' } else { $distros[0] }

        Write-EH "Making $target the default distro..."
        & wsl.exe --set-default $target 2>$null | Out-Null
        $hasDistro = Test-DefaultDistro

        if (-not $hasDistro) {
            Write-EH ""
            Write-EH "$target needs its first-time setup: a Linux username and password."
            Write-EH ""
            Write-EH "Opening $target now. Pick a username (lowercase, no spaces) and a"
            Write-EH "password, then type 'exit' to come back here. If it shows an error"
            Write-EH "instead, type 1 at the next question to send it to us."
            Write-EH ""
            & wsl.exe -d $target
            $hasDistro = Test-DefaultDistro
            if (-not $hasDistro) {
                Write-Err "$target still does not start. Reboot, then paste the same line again."
                Write-EH "To see the error yourself:  wsl -d $target"
                return
            }
        }
    }

    $Script:Step = "hand off to WSL"
    # --- We have a working default distro. Hand off to install.sh inside it. ---
    Write-Ok "WSL is ready."

    Show-CompanyChecklist
    Initialize-SshKey
    Register-WslStartupTask
    Install-ChromeRemoteDesktop
    $Script:Step = "hand off to WSL"
    Write-EH "Handing off to the Jarvis setup inside WSL now..."
    Write-EH ""

    # Ubuntu needs working internet (name lookups included) before anything else.
    # WSL sometimes comes up without it, most often after a Windows restart or
    # update, or when a VPN is connected; restarting WSL is the usual cure.
    function Test-WslNetwork {
        & wsl.exe -e bash -c "getent hosts install.10ofyou.ai >/dev/null 2>&1 || getent hosts raw.githubusercontent.com >/dev/null 2>&1" 2>$null | Out-Null
        return ($LASTEXITCODE -eq 0)
    }
    $Script:Step = "check Ubuntu's name lookups"
    if (-not (Test-WslNetwork)) {
        # The PC itself is online (this script was just downloaded), so this is
        # Ubuntu's own name lookup (DNS). Work out which kind and repair it.
        & wsl.exe -e bash -c "curl -s -m 8 -o /dev/null https://1.1.1.1 || curl -s -m 8 -o /dev/null https://8.8.8.8" 2>$null | Out-Null
        $byAddress = ($LASTEXITCODE -eq 0)
        $resolv = (& wsl.exe -e bash -c "cat /etc/resolv.conf 2>&1" 2>&1 | Out-String)
        Write-Log "WSL DNS failing. reach-by-address=$byAddress resolv.conf: $resolv"
        Write-Warn "This PC is online, but Ubuntu cannot look up website names (its DNS is not answering)."

        # 1. Tailscale inside Ubuntu took over name lookups and is not running.
        if ($resolv -match '100\.100\.100\.100') {
            Write-EH "Ubuntu's lookups go through Tailscale, which is not answering. Starting it..."
            & wsl.exe -u root -e bash -c "systemctl start tailscaled 2>/dev/null || service tailscaled start 2>/dev/null; sleep 4" 2>$null | Out-Null
        }
        # 2. Have Windows answer Ubuntu's lookups directly (DNS tunneling), then
        #    restart WSL. This is the cure when WSL copied unusable name servers
        #    from Windows (the fec0:0:0:ffff:: ones), which happens when a VPN or
        #    Tailscale adapter on Windows is the one WSL reads them from.
        if (-not (Test-WslNetwork)) {
            Write-EH "The usual cure: let Windows answer Ubuntu's lookups directly, then restart WSL."
            Write-EH "Restarting closes any open Ubuntu windows, and Docker Desktop if it is running,"
            Write-EH "for a few seconds."
            if (Confirm-Step "Apply that and restart WSL now?") {
                if (Add-WslConfigValue 'dnsTunneling' 'true') { Write-Log "set dnsTunneling=true in .wslconfig" }
                & wsl.exe --shutdown
                Start-Sleep -Seconds 8
                for ($i = 0; $i -lt 6 -and -not (Test-WslNetwork); $i++) { Start-Sleep -Seconds 5 }
            }
        }
        # 3. Still no lookups: fixed public DNS servers, and stop WSL overwriting them.
        if (-not (Test-WslNetwork)) {
            Write-EH "Still no name lookups. I can point Ubuntu at public DNS servers (1.1.1.1 and"
            Write-EH "8.8.8.8) and stop WSL replacing them. The current file is kept as"
            Write-EH "/etc/resolv.conf.10ofyou-backup."
            if (Confirm-Step "Use public DNS servers in Ubuntu?") {
                & wsl.exe -u root -e bash -c "cp -L /etc/resolv.conf /etc/resolv.conf.10ofyou-backup 2>/dev/null; grep -qs '^generateResolvConf' /etc/wsl.conf || printf '\n[network]\ngenerateResolvConf = false\n' >> /etc/wsl.conf; rm -f /etc/resolv.conf; printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > /etc/resolv.conf" 2>$null | Out-Null
            }
        }
        if (-not (Test-WslNetwork)) {
            $detail = (& wsl.exe -e bash -c "echo by-address: $byAddress; echo resolv.conf:; cat /etc/resolv.conf 2>&1; echo; echo wsl.conf:; cat /etc/wsl.conf 2>&1; echo; echo route:; ip route 2>&1 | head -3; echo; tailscale status 2>&1 | head -3" 2>&1 | Out-String)
            Report-Error "Ubuntu cannot look up website names, so the setup inside it cannot start" $detail
            Write-EH "Things to try, in order:"
            Write-EH "  1. If a VPN is connected on this PC, disconnect it and paste the line again."
            Write-EH "  2. Restart the PC, then paste the line again."
            Write-EH "  3. On a company PC, ask IT whether DNS filtering or the firewall blocks WSL."
            Write-EH "Nothing was installed inside Ubuntu. The Windows steps above are done and are skipped next time."
            return
        }
        Write-Ok "Ubuntu can look up website names again."
    }
    $Script:Step = "hand off to WSL"

    # Run install.sh in an interactive login shell so its prompts (which read from
    # /dev/tty) work. install.sh detects Linux and runs the WSL bootstrap. The
    # download goes to a file first: piping straight into bash reports success
    # even when the download failed.
    # No double quotes inside: Windows PowerShell 5.1 strips them when calling wsl.exe.
    $handoff = 'f=$(mktemp); curl -fsSL $0 -o $f || curl -fsSL $1 -o $f || { echo Could not download the installer.; rm -f $f; exit 97; }; bash $f; rc=$?; rm -f $f; exit $rc'
    & wsl.exe -e bash -lic $handoff $EntryUrl $EntryAlt

    $code = $LASTEXITCODE
    if ($code -ne 0) {
        if ($code -eq 97) {
            Report-Error "the installer could not be downloaded inside Ubuntu" "curl failed for both $EntryUrl and $EntryAlt"
        } else {
            Report-Error "the setup inside WSL exited with code $code" "See ~/.10ofyou/install.log inside Ubuntu for details."
        }
        Write-EH "You can retry by pasting the same line again; it skips what is already done."
    } else {
        Write-Ok "WSL setup finished. Open your Ubuntu terminal to start working."
    }
}

try {
    Invoke-Main
} catch {
    Report-Error "unexpected error" ($_ | Out-String)
    Read-Answer "Press Enter to finish" | Out-Null
} finally {
    if ($Script:Errors -gt 0) { Write-Warn "$Script:Errors problem(s) this run. Log: $LogFile" }
    Send-Queued
}
