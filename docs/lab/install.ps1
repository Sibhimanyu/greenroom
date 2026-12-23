# Greenroom Lab: installs grlab (the tester-device agent) and grlab-helper.exe on this Windows PC.
#
#   irm https://sibhimanyu.github.io/greenroom/lab/install.ps1 | iex      (in PowerShell, "Run as administrator")
#
# Read it first if you like: it is this file. It downloads grlab-windows-<arch>-<version>.zip from the GitHub release
# lab-agent-v<version> of Sibhimanyu/greenroom, checks its SHA-256, unpacks it to a temporary folder and runs
# `grlab.exe install`, which puts both programs in C:\Program Files\Greenroom Lab, adds that folder to PATH, adds the
# firewall rules and starts the "GreenroomLab" service (it announces itself on the normal network; no network setup).
# Running it again upgrades. Remove everything with `grlab uninstall`.
#
# Environment (all optional):
#   $env:GRLAB_VERSION = "0.1.8"      install this version instead of the newest one with a Windows package
#   $env:GRLAB_ZIP     = "C:\x.zip"   install from a local zip (offline labs, testing); a .sha256 beside it is checked
#   $env:GRLAB_NAME    = "Lab PC 1"   the name shown on the lab network (default: the computer's name)
#   $env:GRLAB_DRY_RUN = "1"          download and check, then only print what would be done
#
# This file is plain ASCII on purpose: Windows PowerShell may read it with the wrong code page otherwise.

& {
    $ErrorActionPreference = "Stop"
    $ProgressPreference = "SilentlyContinue"   # Windows PowerShell downloads many times slower with its progress bar

    $repo = "Sibhimanyu/greenroom"
    $tagPrefix = "lab-agent-v"
    $command = "irm https://sibhimanyu.github.io/greenroom/lab/install.ps1 | iex"
    $installed = Join-Path $env:ProgramFiles "Greenroom Lab\grlab.exe"
    $noNetwork = "Can't reach GitHub. Check this PC's internet connection, then run the same command again."
    $dry = [bool]$env:GRLAB_DRY_RUN
    $tmp = $null

    function Step($n, $text) { Write-Host -NoNewline "  [$n/4] $text ... " }

    # The file, or $false when it is not there. Stops with a sentence when GitHub cannot be reached.
    function Fetch($url, $out) {
        try {
            Invoke-WebRequest -UseBasicParsing -TimeoutSec 600 -Uri $url -OutFile $out
            return $true
        } catch {
            if ($_.Exception.Response) { return $false }
            throw $noNetwork
        }
    }

    try {
        if ($env:OS -ne "Windows_NT") { throw "This installs Greenroom Lab's agent on Windows. On a Mac, use install.sh." }
        if ([Environment]::OSVersion.Version.Build -lt 19041) {
            throw "Greenroom Lab needs Windows 10 (version 2004) or later. Update Windows, then run the command again."
        }
        $processor = $env:PROCESSOR_ARCHITEW6432
        if (-not $processor) { $processor = $env:PROCESSOR_ARCHITECTURE }
        switch ($processor) {
            "AMD64" { $arch = "x86_64" }
            "ARM64" { $arch = "arm64" }
            default { throw "This PC's processor ($processor) is not supported. Use a 64-bit Intel, AMD or ARM PC." }
        }
        $me = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        if (-not $dry -and -not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw "This needs an administrator. Right-click PowerShell, choose 'Run as administrator', then run:  $command"
        }
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

        Write-Host ""
        Write-Host "Greenroom Lab agent"
        if ($dry) { Write-Host "Dry run: nothing will be changed." }

        $tmp = Join-Path ([IO.Path]::GetTempPath()) ("grlab-install-" + [Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $tmp | Out-Null

        # --- 1. which version ------------------------------------------------------------------
        if ($env:GRLAB_ZIP) {
            Step 1 "Using a local package"
            if (-not (Test-Path -LiteralPath $env:GRLAB_ZIP)) { throw "There is no file at GRLAB_ZIP=$($env:GRLAB_ZIP). Check the path and run again." }
            Write-Host (Split-Path -Leaf $env:GRLAB_ZIP)
        } else {
            Step 1 "Finding the newest version"
            $version = $env:GRLAB_VERSION
            if (-not $version) {
                # The site publishes the newest version as plain text (no GitHub API, so no rate limit on shared office networks).
                $latest = Join-Path $tmp "latest"
                if (Fetch "https://sibhimanyu.github.io/greenroom/lab/latest" $latest) {
                    $text = (Get-Content -Raw -LiteralPath $latest).Trim()
                    if ($text -match '^\d+\.\d+\.\d+$') {
                        # Use it only if it has a Windows package.
                        $sum = "https://github.com/$repo/releases/download/$tagPrefix$text/grlab-windows-$arch-$text.zip.sha256"
                        if (Fetch $sum (Join-Path $tmp "probe")) { $version = $text }
                    }
                }
            }
            if (-not $version) {
                # /releases (not /releases/latest) so pre-releases count.
                try {
                    $releases = Invoke-RestMethod -UseBasicParsing -TimeoutSec 60 -Uri "https://api.github.com/repos/$repo/releases?per_page=100"
                } catch {
                    if ($_.Exception.Response) { throw "GitHub did not answer. Wait a few minutes, then run the same command again." }
                    throw $noNetwork
                }
                $version = $releases |
                    Where-Object { -not $_.draft -and $_.tag_name -match "^$tagPrefix\d+\.\d+\.\d+$" } |
                    ForEach-Object {
                        $v = $_.tag_name.Substring($tagPrefix.Length)
                        if (@($_.assets | Where-Object { $_.name -eq "grlab-windows-$arch-$v.zip" }).Count) { $v }
                    } |
                    Sort-Object { [version]$_ } -Descending |
                    Select-Object -First 1
                if (-not $version) { throw "No published version has a Windows package yet. Try again later, or set `$env:GRLAB_VERSION." }
            }
            Write-Host $version
        }

        # --- 2. download -------------------------------------------------------------------------
        Step 2 "Downloading"
        if ($env:GRLAB_ZIP) {
            $zip = $env:GRLAB_ZIP
            $sumFile = "$zip.sha256"
            Write-Host "not needed"
        } else {
            $name = "grlab-windows-$arch-$version.zip"
            $url = "https://github.com/$repo/releases/download/$tagPrefix$version/$name"
            $zip = Join-Path $tmp $name
            $sumFile = "$zip.sha256"
            if (-not (Fetch $url $zip) -or -not (Fetch "$url.sha256" $sumFile)) {
                throw "Version $version could not be downloaded. Wait a few minutes, then run the same command again."
            }
            Write-Host "done"
        }

        # --- 3. check it -------------------------------------------------------------------------
        Step 3 "Checking the download"
        $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLower()
        $checked = Test-Path -LiteralPath $sumFile
        if ($checked) {
            $expected = ((Get-Content -Raw -LiteralPath $sumFile).Trim() -split '\s+')[0].ToLower()
            if ($actual -ne $expected) { throw "The download is damaged (SHA-256 mismatch), so nothing was installed. Run the same command again." }
        }
        $pkg = Join-Path $tmp "pkg"
        try { Expand-Archive -LiteralPath $zip -DestinationPath $pkg } catch { throw "The download could not be unpacked, so nothing was installed. Run the same command again." }
        $grlab = Join-Path $pkg "grlab.exe"
        if (-not (Test-Path $grlab) -or -not (Test-Path (Join-Path $pkg "grlab-helper.exe"))) {
            throw "The package is missing grlab.exe or its helper, so nothing was installed."
        }
        $ErrorActionPreference = "Continue"   # a program writing to stderr is not a script error
        & $grlab --version | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "This package does not run on this PC ($processor), so nothing was installed." }
        if ($checked) { Write-Host "ok" } else { Write-Host "no checksum beside the local file (SHA-256 $actual)" }

        # --- 4. install and start the service ----------------------------------------------------
        Step 4 "Installing and starting"
        $arguments = @("install")
        if ($env:GRLAB_NAME) { $arguments += @("--name", $env:GRLAB_NAME) }
        if ($dry) {
            Write-Host ""
            & $grlab @arguments --dry-run
        } else {
            $log = & $grlab @arguments 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) {
                Write-Host "failed"
                Write-Host $log
                throw "Nothing is running yet. Fix what is said above, then run the same command again."
            }
            $up = $false
            foreach ($try in 1..20) {
                & $installed status 2>&1 | Out-Null
                if ($LASTEXITCODE -eq 0) { $up = $true; break }
                Start-Sleep -Seconds 1
            }
            if (-not $up) { throw "The service was installed but does not answer. See:  grlab logs" }
            Write-Host "done"
        }

        Write-Host ""
        Write-Host "Greenroom Lab is installed."
        Write-Host "On the control-room Mac, click Pair on this PC in Greenroom Lab. The code appears on this screen."
        Write-Host "Camera and microphone may need allowing in Settings > Privacy & security."
        Write-Host "Update: run the same command again.   Remove: grlab uninstall  (in a new administrator PowerShell)"
        $global:LASTEXITCODE = 0
    } catch {
        Write-Host ""
        Write-Host $_.Exception.Message -ForegroundColor Red
        $global:LASTEXITCODE = 1
    } finally {
        if ($tmp) { Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue }
    }
}
