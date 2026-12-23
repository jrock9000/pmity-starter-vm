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
# For a class mirror or a test: PMITY_VM_DIR (the folder), PMITY_ASSEMBLE_URL (the assemble script's address),
# PMITY_MIN_MEMORY_MB (the five-node lab's memory floor, 30000; only a test machine lowers it).
#
# The five-node lab (distributed-systems courses and cohorts) uses the same VM five times. In PowerShell:
#     $env:PMITY_NODES=5; curl.exe -fsSLO https://github.com/jrock9000/pmity-starter-vm/releases/download/vm-setup/pmity-vm-windows.bat; .\pmity-vm-windows.bat
# It needs a computer with 32 GB of memory. It imports the VM as mercury, venus, earth, mars and jupiter, joins their
# second network cards to the internal network pmity-intranet and stamps each with its name; inside, each copy then
# takes that name and the address 172.16.10.11-15 (build-ova.sh, step 9b). mars keeps the desktop and the course.

$ErrorActionPreference = 'Stop'
function Fail($msg) { Write-Host ""; Write-Host "ERROR: $msg" -ForegroundColor Red; exit 1 }
function Ok($msg) { Write-Host "  OK   $msg" -ForegroundColor Green }

$vm = 'pmity-lab'
$nodes = if ($env:PMITY_NODES) { $env:PMITY_NODES } else { '1' }
# name, memory in MB, SSH port on this computer (127.0.0.1); mars keeps the class VM's own ports (2222, 8080, 8081)
$nodeList = @(@('mercury', 4096, 2211), @('venus', 4096, 2212), @('earth', 4096, 2213), @('mars', 6144, 0), @('jupiter', 5120, 2215))
$dir = if ($env:PMITY_VM_DIR) { $env:PMITY_VM_DIR } else { Join-Path $HOME 'pmity-vm' }
$src = if ($env:PMITY_ASSEMBLE_URL) { $env:PMITY_ASSEMBLE_URL } else { 'https://github.com/jrock9000/pmity-starter-vm/releases/latest/download/pmity-assemble-vm.bat' }

Write-Host "PMITY class VM setup"
Write-Host ""
if ($nodes -eq '5') { Write-Host "Five-node lab: mercury, venus, earth, mars and jupiter"; Write-Host "" }
elseif ($nodes -ne '1') { Fail "PMITY_NODES is $nodes; use 5 for the five-node lab, or leave it out for the one class VM." }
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
function HasVm($name) { [bool]((& $vbm list vms) -match ('^"' + $name + '" ')) }
# runs VBoxManage quietly and returns its exit code; Windows PowerShell would stop on its error output otherwise
function Vb { $keep = $ErrorActionPreference; $ErrorActionPreference = 'Continue'; & $vbm @args 2>&1 | Out-Null; $rc = $LASTEXITCODE; $ErrorActionPreference = $keep; return $rc }

if ($nodes -eq '5') {
    $line = (& $vbm list hostinfo) | Where-Object { $_ -match '^Memory size' } | Select-Object -First 1
    $mem = if ($line) { [int](($line -split ':')[1] -replace '[^0-9]', '') } else { 0 }
    if ($mem -eq 0) { Fail "VirtualBox did not say how much memory this computer has." }
    $floor = if ($env:PMITY_MIN_MEMORY_MB) { [int]$env:PMITY_MIN_MEMORY_MB } else { 30000 }
    if ($mem -lt $floor) {
        Write-Host "The five-node lab needs a computer with 32 GB of memory; this one has about $([int]($mem / 1024)) GB."
        Write-Host "Nothing was put into VirtualBox. Use the course's five cloud nodes instead."
        exit 1
    }
    foreach ($node in $nodeList) {
        $n = $node[0]; $m = $node[1]; $port = $node[2]
        if (HasVm $n) { Ok "VirtualBox already has a VM named $n; it is left as it is."; continue }
        Write-Host "       Putting $n into VirtualBox (a few minutes) ..."
        & $vbm import $ova --vsys 0 --vmname $n --memory $m --cpus 2 | Out-Null
        if ($LASTEXITCODE -ne 0) { Fail "VirtualBox could not import $n. Open this file again: the nodes already there are kept." }
        $good = $true
        if ((Vb modifyvm $n --nic2 intnet --intnet2 pmity-intranet --nictype2 82540EM) -ne 0) { $good = $false }
        if ((Vb setextradata $n VBoxInternal/Devices/pcbios/0/Config/DmiSystemSerial "pmity-node:$n") -ne 0) { $good = $false }
        if ($good -and $port -ne 0) {
            foreach ($r in 'web', 'api', 'ssh') { Vb modifyvm $n --natpf1 delete $r | Out-Null }
            if ((Vb modifyvm $n --natpf1 "ssh,tcp,127.0.0.1,$port,,22") -ne 0) { $good = $false }
        }
        if (-not $good) {
            Vb unregistervm $n --delete | Out-Null
            Fail "VirtualBox could not set up $n (it was removed again). Open this file again."
        }
        if (-not (HasVm $n)) { Fail "VirtualBox does not list $n after the import." }
        Ok "$n is in VirtualBox"
    }
    Write-Host ""
    Write-Host "Done. Five VMs are in VirtualBox: mercury, venus, earth, mars and jupiter."
    Write-Host "Start mars (click it, then Start): it has the desktop and the course. Start the other four with"
    Write-Host "Start > Headless Start. Log in as student, password pmity. From mars: ssh mercury (or venus, earth, jupiter)."
    exit 0
}

if (HasVm $vm) {
    Ok "VirtualBox already has a VM named $vm; it is left as it is."
} else {
    Write-Host "       Putting the VM into VirtualBox (a few minutes) ..."
    & $vbm import $ova | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail "VirtualBox could not import the VM. Open VirtualBox, choose File > Import Appliance and pick $ova" }
    if (-not (HasVm $vm)) { Fail "VirtualBox does not list $vm after the import." }
    Ok "the VM $vm is in VirtualBox"
}
Write-Host ""
Write-Host "Done. Open VirtualBox, click $vm, then click Start. Log in as student, password pmity."
exit 0
