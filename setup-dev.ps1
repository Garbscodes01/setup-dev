<#
    setup-dev.ps1 — Plug & Play Windows Dev Environment Bootstrap
    -------------------------------------------------------------
    Usage:
      1) Right–click the file → Run with PowerShell  (or run from an elevated PowerShell: .\setup-dev.ps1)
      2) Sit back and watch. The script will:
         - Ensure Admin, TLS 1.2, and package managers are ready
         - Install core tools (Git, Node, Python, JDK 25 attempt, Android Studio, VS Code, etc.)
         - Configure Git (prompts your name/email once)
         - Set JAVA_HOME if JDK is found
         - Generate SSH keys (if absent), start ssh-agent, and add the key
         - Create C:\dev and do quick sanity checks

    Notes:
      - Requires Windows 10/11
      - Uses winget (preferred) and Chocolatey as fallback
      - JDK 25 vendor IDs vary; script tries several common IDs
#>

#-------------------------------
# Helper: Elevation check & relaunch
#-------------------------------
$currIdentity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($currIdentity)
$admin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $admin) {
  Write-Host "[i] Elevation required — relaunching as Administrator..." -ForegroundColor Yellow
  $psi = New-Object System.Diagnostics.ProcessStartInfo "PowerShell"
  $psi.Arguments = "-ExecutionPolicy Bypass -File `"$PSCommandPath`""
  $psi.Verb = "RunAs"
  try {
    [System.Diagnostics.Process]::Start($psi) | Out-Null
    exit
  } catch {
    Write-Host "[!] Admin elevation refused. Please run this script as Administrator." -ForegroundColor Red
    exit 1
  }
}

#-------------------------------
# Helper: Make errors fail fast
#-------------------------------
$ErrorActionPreference = "Stop"

#-------------------------------
# Helper: Ensure TLS 1.2 for downloads
#-------------------------------
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072

#-------------------------------
# Helper: Idempotent folder
#-------------------------------
$DevRoot = "C:\dev"
if (-not (Test-Path $DevRoot)) { New-Item -ItemType Directory -Path $DevRoot | Out-Null }

#-------------------------------
# Helper: Write section header
#-------------------------------
function Section($title) {
  Write-Host "`n==================================================" -ForegroundColor Cyan
  Write-Host "  $title" -ForegroundColor Cyan
  Write-Host "==================================================`n" -ForegroundColor Cyan
}

#-------------------------------
# Helper: Test command presence
#-------------------------------
function Has-Command($name) {
  return [bool](Get-Command $name -ErrorAction SilentlyContinue)
}

#-------------------------------
# Install Chocolatey (if missing)
#-------------------------------
function Ensure-Choco {
  if (Has-Command choco) {
    Write-Host "[i] Chocolatey already installed."
    return
  }
  Section "Installing Chocolatey"
  Set-ExecutionPolicy Bypass -Scope Process -Force
  $chocoScript = 'https://community.chocolatey.org/install.ps1'
  iwr $chocoScript -UseBasicParsing | iex
  if (-not (Has-Command choco)) { throw "Chocolatey installation failed." }
  Write-Host "[✓] Chocolatey installed."
}

#-------------------------------
# Winget helpers
#-------------------------------
function Has-Winget {
  return (Get-Command winget -ErrorAction SilentlyContinue) -ne $null
}

function Install-With-Winget($id) {
  if (-not (Has-Winget)) { return $false }
  try {
    Write-Host "[winget] Installing $id ..."
    winget install --id $id -e --accept-package-agreements --accept-source-agreements --silent
    return $true
  } catch {
    Write-Host "[x] winget failed for $id: $($_.Exception.Message)"
    return $false
  }
}

#-------------------------------
# Chocolatey installer helper
#-------------------------------
function Install-With-Choco($name) {
  Ensure-Choco
  try {
    Write-Host "[choco] Installing $name ..."
    choco install $name -y --no-progress
    return $true
  } catch {
    Write-Host "[x] chocolatey failed for $name: $($_.Exception.Message)"
    return $false
  }
}

#-------------------------------
# Install a package via winget with choco fallback
#-------------------------------
function Install-Package($wingetId, $chocoName = $null) {
  if ($wingetId) {
    if (Install-With-Winget $wingetId) { return $true }
  }
  if ($chocoName) {
    if (Install-With-Choco $chocoName) { return $true }
  }
  return $false
}

#-------------------------------
# Git + base tools
#-------------------------------
Section "Installing Core Tools"

# Git
if (-not (Has-Command git)) {
  if (-not (Install-Package "Git.Git" "git")) { throw "Failed to install Git." }
} else { Write-Host "[i] Git already present." }

# Node.js LTS
if (-not (Has-Command node)) {
  if (-not (Install-Package "OpenJS.NodeJS.LTS" "nodejs-lts")) {
    Write-Host "[!] Node install skipped (winget/choco failed)."
  }
} else { Write-Host "[i] Node already present." }

# Python
if (-not (Has-Command python)) {
  if (-not (Install-Package "Python.Python.3" "python")) {
    Write-Host "[!] Python install skipped."
  }
} else { Write-Host "[i] Python already present." }

# VS Code
if (-not (Has-Command code)) {
  if (-not (Install-Package "Microsoft.VisualStudioCode" "vscode")) {
    Write-Host "[!] VS Code install skipped."
  }
} else { Write-Host "[i] VS Code already present." }

# Postman (optional)
Install-Package "Postman.Postman" "postman" | Out-Null

# Docker Desktop (optional)
Install-Package "Docker.DockerDesktop" "docker-desktop" | Out-Null

# XAMPP (optional)
Install-Package "ApacheFriends.Xampp" "xampp" | Out-Null

#-------------------------------
# Android Studio
#-------------------------------
Section "Installing Android Studio"
if (-not (Has-Command studio64)) {
  if (-not (Install-Package "Google.AndroidStudio" $null)) {
    Write-Host "[!] Android Studio install skipped (winget failed). You can install manually later."
  }
} else { Write-Host "[i] Android Studio already present." }

#-------------------------------
# JDK 25 (try multiple vendors)
#-------------------------------
Section "Installing JDK 25 (best-effort)"
$jdkInstalled = $false
$jdkCandidateIds = @(
  # Common/likely winget IDs for JDK 25 across vendors.
  "Oracle.JDK.25",
  "Oracle.JDK.25.0.0",
  "EclipseAdoptium.Temurin.25.JDK",
  "Microsoft.OpenJDK.25",
  "Azul.Zulu.25.JDK"
)

foreach ($id in $jdkCandidateIds) {
  if (Install-With-Winget $id) { $jdkInstalled = $true; break }
}

if (-not $jdkInstalled) {
  Write-Host "[!] Could not auto-install JDK 25 via winget. If you already installed it manually, the script will still set JAVA_HOME below." -ForegroundColor Yellow
}

#-------------------------------
# Try to locate JDK and set JAVA_HOME
#-------------------------------
Section "Configuring JAVA_HOME"
$jdkPaths = @(
  "$Env:ProgramFiles\Java\jdk-25",
  "$Env:ProgramFiles\Java\jdk-25.0.0",
  "$Env:ProgramFiles\Eclipse Adoptium\jdk-25*",
  "$Env:ProgramFiles\Microsoft\jdk-25*",
  "$Env:ProgramFiles\Zulu\zulu-25*",
  "$Env:ProgramFiles\Java\jdk-*"
)

$foundJdk = $null
foreach ($p in $jdkPaths) {
  $matches = Get-ChildItem -Path $p -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer }
  if ($matches) {
    $foundJdk = $matches | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    break
  }
}

if ($foundJdk) {
  $jdkHome = $foundJdk.FullName
  [Environment]::SetEnvironmentVariable("JAVA_HOME", $jdkHome, "Machine")
  $path = [Environment]::GetEnvironmentVariable("Path","Machine")
  if ($path -notmatch [Regex]::Escape("%JAVA_HOME%\bin")) {
    [Environment]::SetEnvironmentVariable("Path", "$path;%JAVA_HOME%\bin", "Machine")
  }
  Write-Host "[✓] JAVA_HOME set to: $jdkHome"
} else {
  Write-Host "[!] JDK folder not found automatically. If JDK 25 is installed, set JAVA_HOME manually to its directory." -ForegroundColor Yellow
}

#-------------------------------
# Git configuration (one-time prompts)
#-------------------------------
Section "Configuring Git"
# Only prompt if not already set
$existingName  = git config --global user.name 2>$null
$existingEmail = git config --global user.email 2>$null

if (-not $existingName)  { $name  = Read-Host "Enter your Git user.name (e.g., Ahmod Garbadeen)"; if ($name)  { git config --global user.name "$name" } }
else { Write-Host "[i] Git user.name already set to '$existingName'." }

if (-not $existingEmail) { $email = Read-Host "Enter your Git user.email (e.g., you@example.com)"; if ($email) { git config --global user.email "$email" } }
else { Write-Host "[i] Git user.email already set to '$existingEmail'." }

git config --global init.defaultBranch main
git config --global core.autocrlf true
git config --global core.longpaths true
git config --global credential.helper manager

#-------------------------------
# SSH keys (generate if absent), start agent, add key
#-------------------------------
Section "SSH Keys & Agent"
$sshDir = Join-Path $Env:USERPROFILE ".ssh"
if (-not (Test-Path $sshDir)) { New-Item -ItemType Directory -Path $sshDir | Out-Null }

$priv = Join-Path $sshDir "id_ed25519"
$pub  = "$priv.pub"

if (-not (Test-Path $priv)) {
  $emailHint = (git config --global user.email)
  if (-not $emailHint) { $emailHint = "$Env:UserName@localhost" }
  Write-Host "[i] Generating SSH key (ed25519) ..."
  ssh-keygen -t ed25519 -C "$emailHint" -f $priv -N ""
} else {
  Write-Host "[i] SSH private key already exists — skipping generation."
}

# Ensure OpenSSH client
$cap = (Get-WindowsCapability -Online | ? Name -like 'OpenSSH.Client*')
if ($cap.State -ne "Installed") {
  Section "Installing OpenSSH Client"
  Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0 | Out-Null
}

# Start ssh-agent & add key
Set-Service -Name ssh-agent -StartupType Automatic
Start-Service ssh-agent
try {
  ssh-add $priv | Out-Null
  Write-Host "[✓] SSH key added to agent."
} catch {
  Write-Host "[!] Couldn't add SSH key to agent: $($_.Exception.Message)"
}

# Show public key for user to copy to GitHub
Write-Host "`n=== Public key (add this to GitHub → Settings → SSH and GPG keys) ===" -ForegroundColor Green
Get-Content $pub
Write-Host "====================================================================`n" -ForegroundColor Green

#-------------------------------
# Quick sanity checks
#-------------------------------
Section "Sanity Checks"
try { git --version } catch { Write-Host "[!] git not responding." -ForegroundColor Yellow }
try { node -v } catch { Write-Host "[i] node not found (skipped earlier)." -ForegroundColor Yellow }
try { python --version } catch { Write-Host "[i] python not found (skipped earlier)." -ForegroundColor Yellow }
try { java -version } catch { Write-Host "[i] java not found (install JDK manually if needed)." -ForegroundColor Yellow }
try { javac -version } catch { Write-Host "[i] javac not found (install JDK manually if needed)." -ForegroundColor Yellow }

#-------------------------------
# Done
#-------------------------------
Section "All Done"
Write-Host "• If you saw your PUBLIC KEY above, copy it into GitHub → Settings → SSH and GPG keys." -ForegroundColor White
Write-Host "• Close and reopen terminals to refresh PATH (or sign out/in)." -ForegroundColor White
Write-Host "• Happy hacking! Your base toolchain should be ready." -ForegroundColor White
