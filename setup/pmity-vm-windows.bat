<# : batch part: double-click this file in Windows; it runs the PowerShell part below.
@echo off
setlocal
set "PMITY_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s = [IO.File]::ReadAllText($env:PMITY_SELF); Invoke-Expression $s"
set "RC=%ERRORLEVEL%"
echo.
pause
exit /b %RC%
#>
# pmity-vm-windows.bat: gets the PMITY class VM ready on Windows. The course page's Windows button downloads this
# file; the student opens it (if Windows says "Windows protected your PC": More info, then Run anyway).
#
# What it does:
#   1. makes the folder pmity-vm in your home folder (C:\Users\<you>\pmity-vm)
#   2. downloads the class VM's assemble script into it and runs it: that script downloads the VM in pieces (about
#      3.7 GB), checks every piece, joins them into pmity-lab.ova and checks it; the pieces are then deleted
#   3. if VirtualBox is installed, puts the VM into VirtualBox (once: a VM named pmity-lab already there is left alone)
# Running it again is safe: it downloads only what is still missing and never imports twice.
# For a class mirror or a test: PMITY_VM_DIR (the folder), PMITY_ASSEMBLE_URL (the assemble script's address).

$ErrorActionPreference = 'Stop'
function Fail($msg) { Write-Host ""; Write-Host "ERROR: $msg" -ForegroundColor Red; exit 1 }
function Ok($msg) { Write-Host "  OK   $msg" -ForegroundColor Green }

$vm = 'pmity-lab'
$dir = if ($env:PMITY_VM_DIR) { $env:PMITY_VM_DIR } else { Join-Path $HOME 'pmity-vm' }
$src = if ($env:PMITY_ASSEMBLE_URL) { $env:PMITY_ASSEMBLE_URL } else { 'https://github.com/jrock9000/pmity-starter-vm/releases/latest/download/pmity-assemble-vm.bat' }

Write-Host "PMITY class VM setup"
Write-Host ""
try { New-Item -ItemType Directory -Force -Path $dir | Out-Null } catch { Fail "could not make the folder $dir" }
Set-Location -LiteralPath $dir
$asm = Join-Path $dir 'pmity-assemble-vm.bat'
$ova = Join-Path $dir 'pmity-lab.ova'
Write-Host "  Folder: $dir"

# the assemble script carries the checksums of the current VM, so it is fetched fresh each time
$new = "$asm.new"
$got = $false
$curl = Get-Command curl.exe -ErrorAction SilentlyContinue
if ($curl) {
    & $curl.Source -fsSL --retry 3 --connect-timeout 20 -o $new $src
    $got = ($LASTEXITCODE -eq 0)
} else {
    try {
        $ProgressPreference = 'SilentlyContinue'
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $src -OutFile $new -UseBasicParsing
        $got = $true
    } catch { $got = $false }
}
if ($got -and (Test-Path -LiteralPath $new) -and ((Get-Item -LiteralPath $new).Length -gt 0)) {
    Move-Item -LiteralPath $new -Destination $asm -Force
} else {
    if (Test-Path -LiteralPath $new) { Remove-Item -LiteralPath $new -Force }
    if (-not (Test-Path -LiteralPath $asm)) { Fail "could not download the VM's assemble script. Check the internet connection, then open this file again." }
    Write-Host "  (could not reach the internet; using the assemble script already in this folder)"
}
Write-Host ""

# run the assemble script's PowerShell part in a child PowerShell (its own pause is in its batch part, not run here)
$env:PMITY_SELF = $asm
$ps = (Get-Process -Id $PID).Path
& $ps -NoProfile -ExecutionPolicy Bypass -Command '$s = [IO.File]::ReadAllText($env:PMITY_SELF); Invoke-Expression $s'
if ($LASTEXITCODE -ne 0) { Fail "the VM is not ready yet (the reason is above). Open this file again: it continues where it stopped." }
if (-not (Test-Path -LiteralPath $ova)) { Fail "pmity-lab.ova is not in $dir" }
# the assemble script checked pmity-lab.ova against its published checksum, so the pieces are no longer needed
Get-ChildItem -LiteralPath $dir -Filter 'pmity-lab.ova.part*' | Remove-Item -Force
Ok "pieces deleted"

Write-Host ""
$vbm = $null
$cands = @()
if ($env:VBOX_MSI_INSTALL_PATH) { $cands += (Join-Path $env:VBOX_MSI_INSTALL_PATH 'VBoxManage.exe') }
if ($env:ProgramFiles) { $cands += (Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe') }
foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { $vbm = $c; break } }
if (-not $vbm) { $g = Get-Command VBoxManage -ErrorAction SilentlyContinue; if ($g) { $vbm = $g.Source } }
if (-not $vbm) {
    Write-Host "VirtualBox is not installed yet, so the VM is ready but not in VirtualBox."
    Write-Host "Install VirtualBox 7 from virtualbox.org, then open this file again: it does not download the VM again,"
    Write-Host "it only puts it into VirtualBox. (Another hypervisor: import $ova in it.)"
    exit 0
}
function HasVm { (& $vbm list vms) -match ('^"' + $vm + '" ') }
if (HasVm) {
    Ok "VirtualBox already has a VM named $vm; it is left as it is."
} else {
    Write-Host "       Putting the VM into VirtualBox (a few minutes) ..."
    & $vbm import $ova | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail "VirtualBox could not import the VM. Open VirtualBox, choose File > Import Appliance and pick $ova" }
    if (-not (HasVm)) { Fail "VirtualBox does not list $vm after the import." }
    Ok "the VM $vm is in VirtualBox"
}
Write-Host ""
Write-Host "Done. Open VirtualBox, click $vm, then click Start. Log in as student, password pmity."
exit 0
