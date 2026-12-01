# PMITY Starter class VM

Downloads of the ready-made class virtual machine (VM) for **Your First Platform on One Machine**, the one-day PMITY Starter
course (`pmity-starter-00-meetup`). The course page is at https://pmity.com/starter/.

## Get the VM

One script downloads the VM, checks it and puts it together. You do not download the pieces by hand.
Paste each line and press Enter after each.

**Windows** (open PowerShell: Start menu, type PowerShell, press Enter)

```
mkdir $HOME\pmity-vm -Force; cd $HOME\pmity-vm
curl.exe -L -O https://github.com/jrock9000/pmity-starter-vm/releases/latest/download/pmity-assemble-vm.bat
.\pmity-assemble-vm.bat
```

**Linux or Intel Mac** (open Terminal)

```
mkdir -p ~/pmity-vm && cd ~/pmity-vm
curl -L -O https://github.com/jrock9000/pmity-starter-vm/releases/latest/download/pmity-assemble-vm.sh
bash pmity-assemble-vm.sh
```

The script downloads every piece (about 3.7 GB in all), checks each one, joins them into `pmity-lab.ova` and checks the
result. It ends with `pmity-lab.ova is complete`; the file is then in the folder `pmity-vm` in your home folder. You need
about 8 GB of free disk space while it runs. If the download is cut off, run the last line again: it continues where it
stopped and downloads only what is still missing. With every piece already in the folder (from a USB stick), the script
needs no internet.

Without typing: open the newest release, https://github.com/jrock9000/pmity-starter-vm/releases/latest, save
`pmity-assemble-vm.bat` (Windows) or `pmity-assemble-vm.sh` (Linux, Intel Mac) into an empty folder, then double-click the
`.bat` (Windows), or open Terminal, type `bash` and a space, drag the `.sh` into the window and press Enter.

Then import `pmity-lab.ova` into VirtualBox (File, Import Appliance), start the VM and log in as `student`, password
`pmity`. Follow the course page's "Before class" steps from there.

The image is for Intel and AMD (x86-64) computers. On an Apple-silicon Mac, follow the course page's Apple-silicon path instead.

## How it is made

Each release is built from scratch on GitHub's own build machine by `.github/workflows/vm-release.yml`, from the course's
build scripts (`ova/build-ova.sh`, `ova/update-ova.sh`), and boot-tested by `ova/test-ova.sh` before anything is published.
The release tag is `starter-vm-` followed by the first 12 characters of the `.ova` file's SHA-256 checksum.
