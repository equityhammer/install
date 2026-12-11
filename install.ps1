# Equity Hammer - universal Windows entry point (PowerShell).
#
# One command for a Windows client, pasted into PowerShell:
#
#   irm https://raw.githubusercontent.com/equityhammer/install/main/install.ps1 | iex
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

$EntryUrl = 'https://raw.githubusercontent.com/equityhammer/install/main/install.sh'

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
        version = '2026-12-11'; context = $Context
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
    Write-EH "Type or paste as much as you like, blank lines included. When"
    Write-EH "nothing new has come in for 5 seconds I will ask whether to send it."
    Write-EH "Press Enter now, before typing anything, to cancel."
    $lines = @()
    while ($true) {
        $waited = 0
        while (-not [Console]::KeyAvailable -and $waited -lt 50) { Start-Sleep -Milliseconds 100; $waited++ }
        if ([Console]::KeyAvailable) {
            $l = [Console]::ReadLine()
            if ($lines.Count -eq 0 -and -not $l) { break }
            $lines += $l
            continue
        }
        if ($lines.Count -eq 0) { continue }
        $a = Read-Host "[10ofYou] Send this ($($lines.Count) line(s))? y = send, n = keep typing"
        if ($a -match '^(y|yes)$') { break }
        elseif ($a -match '^(n|no)?$') { Write-EH "Keep going; I will ask again after 5 quiet seconds." }
        else { $lines += $a }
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
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList '-NoExit','-Command','wsl --install'
        Write-EH ""
        Write-EH "Next steps, in order:"
        Write-EH "  1. Approve the User Account Control (UAC) prompt."
        Write-EH "  2. Let the install finish, then REBOOT when it asks."
        Write-EH "  3. After reboot, Ubuntu opens and asks you to pick a"
        Write-EH "     username and password. Complete that."
        Write-EH "  4. Open PowerShell again and paste the SAME line you just"
        Write-EH "     ran. This time it launches the setup inside WSL."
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

function Invoke-Main {
    Write-EH "10ofYou.ai installer (Windows)"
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
        return @($raw | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ -ne '' })
    }

    $hasDistro = Test-DefaultDistro

    if (-not $hasDistro) {
        $distros = Get-WslDistros
        if ($distros.Count -eq 0) {
            Write-Warn "WSL is present but no Linux distro is installed."
            Invoke-WslInstall "Install the default Ubuntu distro now? Requires a reboot."
            return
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
            Write-EH "$target is installed but not set up yet. Usually its first-time"
            Write-EH "username and password were never chosen, or a reboot is pending."
            Write-EH ""
            Write-EH "Opening $target now. If it asks for a username and password, pick"
            Write-EH "them, then type 'exit'. If it shows an error instead, reboot and try"
            Write-EH "again, or send that error to Jarvis."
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
    Write-EH "Handing off to the Jarvis setup inside WSL now..."
    Write-EH ""

    # Run install.sh in an interactive login shell so its prompts (which read from
    # /dev/tty) work. install.sh detects Linux and runs the WSL bootstrap.
    & wsl.exe -e bash -lic "curl -fsSL '$EntryUrl' | bash"

    $code = $LASTEXITCODE
    if ($code -ne 0) {
        Report-Error "the setup inside WSL exited with code $code" "See ~/.10ofyou/install.log inside Ubuntu for details."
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
