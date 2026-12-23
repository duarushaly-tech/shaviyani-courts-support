# Builds Shaviyani Courts Support on a Windows PC. Started by "Build Courts Support.cmd".
# Same steps as .github/workflows/scs-windows.yml, but keeps everything between builds.
# Uses C:\scs (tools), C:\scs\app (its own copy of the source) and C:\scs\out (the installers).
# It never touches C:\scs\src and publishes nothing.
param([string]$Ref = 'origin/scs-build')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'

$Repo = 'https://github.com/duarushaly-tech/shaviyani-courts-support'
$PartsTag = 'parts-1'
$VcpkgCommit = '9e593bb18ea69cc5095e012465dcd675a822ed0d'
$Rust = '1.75'
$Root = 'C:\scs'
$App = "$Root\app"
$Out = "$Root\out"
$Flutter = "$Root\flutter"
$Vcpkg = "$Root\vcpkg"

New-Item -ItemType Directory -Force $Root, $Out | Out-Null
$LogFile = "$Out\build.log"
$Log = New-Object IO.StreamWriter($LogFile, $false)
$Log.AutoFlush = $true
$Clock = [Diagnostics.Stopwatch]::StartNew()

function Say([string]$Text, [string]$Color = 'Cyan') {
    $line = '[{0:hh\:mm\:ss}] {1}' -f $Clock.Elapsed, $Text
    Write-Host $line -ForegroundColor $Color
    $Log.WriteLine($line)
}

# Runs a program, shows and logs what it prints, and stops the build when it fails.
function Run([string]$Exe, [string[]]$Arguments) {
    $Log.WriteLine("> $Exe $Arguments")
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'   # Windows PowerShell turns stderr lines into errors
    & $Exe @Arguments 2>&1 | ForEach-Object { $l = "$_"; Write-Host $l; $Log.WriteLine($l) }
    $code = $LASTEXITCODE
    $ErrorActionPreference = $old
    if ($code -ne 0) { throw "$([IO.Path]::GetFileName($Exe)) failed (code $code)" }
}

function Get-Verified([string]$Url, [string]$File, [string]$Sha) {
    if ((Test-Path $File) -and (Get-FileHash $File -Algorithm SHA256).Hash -eq $Sha) { return }
    Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $File
    if ((Get-FileHash $File -Algorithm SHA256).Hash -ne $Sha) {
        Remove-Item $File
        throw "Wrong checksum: $Url"
    }
}

# Copies only when the content differs, so unchanged files are not compiled again.
function Copy-Changed([string]$From, [string]$To) {
    if ((Test-Path $To) -and (Get-FileHash $From).Hash -eq (Get-FileHash $To).Hash) { return }
    New-Item -ItemType Directory -Force (Split-Path $To) | Out-Null
    Copy-Item $From $To -Force
}

function Update-Path {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
        [Environment]::GetEnvironmentVariable('Path', 'User') + ";$env:USERPROFILE\.cargo\bin"
}

function Find-VisualStudio {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path $vswhere)) { return $null }
    & $vswhere -products * -version '[17.0,18.0)' -latest -property installationPath `
        -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 Microsoft.VisualStudio.Component.VC.CMake.Project |
        Select-Object -First 1
}

# The "python" of the Microsoft Store is a stub that only opens the store.
function Find-Python {
    foreach ($c in (Get-Command python.exe, py.exe -All -ErrorAction SilentlyContinue)) {
        if ($c.Source -like '*\WindowsApps\*') { continue }
        $p = & $c.Source -c 'import sys; print(sys.executable if sys.version_info[0] == 3 else str())' 2>$null
        if ($LASTEXITCODE -eq 0 -and $p) { return "$p" }
    }
    return $null
}

function Install-Tools {
    Update-Path
    $missing = @()
    if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) { $missing += 'Git.Git' }
    if (-not (Find-Python)) { $missing += 'Python.Python.3.12' }
    if (-not (Get-Command rustup.exe -ErrorAction SilentlyContinue)) { $missing += 'Rustlang.Rustup' }
    if (-not (Find-VisualStudio)) { $missing += 'Microsoft.VisualStudio.2022.BuildTools' }
    if (-not $missing) { return }
    Say "These programs are needed and will be installed: $($missing -join ', ')" 'Yellow'
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        throw 'winget is missing. Install "App Installer" from the Microsoft Store, then try again.'
    }
    Read-Host 'Press Enter to install them, or close this window to stop' | Out-Null
    foreach ($id in $missing) {
        Say "Installing $id"
        $a = @('install', '--id', $id, '-e', '--source', 'winget', '--accept-package-agreements', '--accept-source-agreements')
        if ($id -like '*BuildTools') {
            $a += @('--override', '--passive --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended')
        }
        Run 'winget.exe' $a
    }
    Update-Path
    if (-not (Find-VisualStudio)) { throw 'Visual Studio C++ tools were not found after installing. Restart the PC and try again.' }
    if (-not (Find-Python)) { throw 'Python was not found after installing. Restart the PC and try again.' }
}

# Flutter needs to make links between folders, which Windows allows in Developer Mode only.
function Confirm-DeveloperMode {
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
    $on = { (Get-ItemProperty $key -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense -eq 1 }
    while (-not (& $on)) {
        Say 'Turn on "Developer Mode" in the settings window that opens. The build needs it.' 'Yellow'
        Start-Process 'ms-settings:developers'
        Read-Host 'Press Enter when it is on' | Out-Null
    }
}

function Get-Source {
    if (-not (Test-Path "$App\.git")) {
        Run 'git.exe' @('clone', '--no-checkout', '-c', 'core.autocrlf=false', '-c', 'core.eol=lf', '-c', 'core.longpaths=true', $Repo, $App)
    }
    Run 'git.exe' @('-C', $App, 'fetch', '--force', '--tags', 'origin')
    Run 'git.exe' @('-C', $App, 'checkout', '--force', '--detach', $Ref)
    Run 'git.exe' @('-C', $App, '-c', 'core.autocrlf=false', '-c', 'core.eol=lf', 'submodule', 'update', '--init', '--recursive', '--force')
}

function Get-Parts {
    $dir = "$Root\parts\$PartsTag"
    if (-not (Test-Path "$dir\flutter_ffi.sha256")) {
        New-Item -ItemType Directory -Force $dir | Out-Null
        Invoke-WebRequest -UseBasicParsing -Uri "$Repo/releases/download/$PartsTag/scs-build-parts.zip" -OutFile "$dir.zip"
        Expand-Archive "$dir.zip" $dir -Force
    }
    $want = (Get-Content "$dir\flutter_ffi.sha256" -TotalCount 1).Trim()
    if ((Get-FileHash "$App\src\flutter_ffi.rs" -Algorithm SHA256).Hash -ne $want) {
        throw "src/flutter_ffi.rs changed: new parts must be made on GitHub first (tell Claude: new parts-N tag)"
    }
    $base = (Resolve-Path "$dir\bridge").Path
    Get-ChildItem $base -Recurse -File | ForEach-Object { Copy-Changed $_.FullName ($App + $_.FullName.Substring($base.Length)) }
}

function Install-Clang {
    if (Test-Path "$Root\llvm\bin\libclang.dll") { return }
    Get-Verified 'https://files.pythonhosted.org/packages/b3/6b/a631fe18dd130da90ebe42e514d6bc462a8933ccb3dc13c89fa718b0c871/libclang-15.0.6.1-py2.py3-none-win_amd64.whl' "$Root\libclang.zip" '85afb47630d2070e74b886040ceea1846097ca53cc88d0f1d7751d0f49220028'
    Expand-Archive "$Root\libclang.zip" "$Root\libclang" -Force
    New-Item -ItemType Directory -Force "$Root\llvm\bin" | Out-Null
    $dll = Get-ChildItem "$Root\libclang" -Recurse -Filter libclang.dll | Select-Object -First 1
    Copy-Item $dll.FullName "$Root\llvm\bin\libclang.dll"
}

function Install-Flutter {
    if (-not (Test-Path "$Flutter\bin\flutter.bat")) {
        Get-Verified 'https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_3.24.5-stable.zip' "$Root\flutter.zip" 'b8a7485acd3c6fb23a76b7ac09f89e8d93d62fbff7147c6f5f8c5686d949eeac'
        Run "$env:SystemRoot\System32\tar.exe" @('-xf', "$Root\flutter.zip", '-C', $Root)
        Remove-Item "$Root\flutter.zip"
    }
    $env:Path = "$Flutter\bin;$env:Path"
    if (-not (Test-Path "$Flutter\scs-engine-ok")) {
        Run "$Flutter\bin\flutter.bat" @('precache', '--windows')
        Get-Verified 'https://github.com/rustdesk/engine/releases/download/main/windows-x64-release.zip' "$Root\engine.zip" 'ec8cabf36ee4ff24c8d98de25b00e70781eb03876265aee84d0fe554a110036e'
        Expand-Archive "$Root\engine.zip" "$Root\engine" -Force
        Copy-Item "$Root\engine\*" "$Flutter\bin\cache\artifacts\engine\windows-x64-release\" -Recurse -Force
        Set-Content "$Flutter\scs-engine-ok" 'RustDesk engine installed'
    }
    $menu = "$Flutter\packages\flutter\lib\src\material\dropdown_menu.dart"
    if (-not (Select-String -Path $menu -Pattern 'bool _enableFilter = false;' -SimpleMatch -Quiet)) {
        Run 'git.exe' @('-C', $Flutter, 'apply', '--ignore-whitespace', "$App\.github\patches\flutter_3.24.4_dropdown_menu_enableFilter.diff")
    }
}

function Install-Libraries([string]$Vs) {
    if (-not (Test-Path "$Vcpkg\.git")) { Run 'git.exe' @('clone', 'https://github.com/microsoft/vcpkg', $Vcpkg) }
    $head = & git.exe -C $Vcpkg rev-parse HEAD
    if ($head -ne $VcpkgCommit) {
        Run 'git.exe' @('-C', $Vcpkg, 'fetch', 'origin', $VcpkgCommit)
        Run 'git.exe' @('-C', $Vcpkg, 'checkout', $VcpkgCommit)
    }
    if ($head -ne $VcpkgCommit -or -not (Test-Path "$Vcpkg\vcpkg.exe")) {
        Run "$env:SystemRoot\System32\cmd.exe" @('/c', "$Vcpkg\bootstrap-vcpkg.bat", '-disableMetrics')
    }
    $env:VCPKG_ROOT = $Vcpkg
    $env:VCPKG_VISUAL_STUDIO_PATH = $Vs
    $env:VCPKG_DEFAULT_HOST_TRIPLET = 'x64-windows-static'
    Run "$Vcpkg\vcpkg.exe" @('install', '--triplet', 'x64-windows-static', "--x-install-root=$Vcpkg\installed", '--disable-metrics')
}

# Takes over the settings that Visual Studio's own command prompt would have.
function Enter-VisualStudio([string]$Vs) {
    $bat = "$Vs\VC\Auxiliary\Build\vcvars64.bat"
    foreach ($line in (& "$env:SystemRoot\System32\cmd.exe" /c "`"$bat`" >nul && set")) {
        if ($line -match '^([^=]+)=(.*)$') { [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process') }
    }
    if (-not $env:VCINSTALLDIR) { throw 'Visual Studio C++ settings could not be loaded' }
    $env:VCPKG_ROOT = $Vcpkg   # vcvars may point it at Visual Studio's own copy
}

function Build-App([string]$Python) {
    $env:LIBCLANG_PATH = "$Root\llvm\bin"
    $env:RUSTUP_TOOLCHAIN = $Rust
    # About 2 GB of memory for each compiler that runs at the same time.
    $gb = [int]((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
    $env:CARGO_BUILD_JOBS = [string][Math]::Max(2, [Math]::Min([Environment]::ProcessorCount, [int]($gb / 2)))
    # A fresh build date every time: installed copies compare it to see which one is newer.
    Remove-Item "$App\src\version.rs" -ErrorAction SilentlyContinue
    (Get-Item "$App\build.rs").LastWriteTime = Get-Date

    Push-Location "$App\flutter"
    Run "$Flutter\bin\flutter.bat" @('pub', 'get', '--enforce-lockfile')
    Pop-Location
    Run $Python @('build.py', '--portable', '--flutter', '--skip-portable-pack', '--hwcodec', '--vram')
}

function Build-Installer([string]$Python) {
    $stage = "$App\rustdesk"
    if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
    Copy-Item "$App\flutter\build\windows\x64\runner\Release" $stage -Recurse

    $usb = "$Root\usbmmidd"
    Get-Verified 'https://github.com/rustdesk-org/rdev/releases/download/usbmmidd_v2/usbmmidd_v2.zip' "$usb.zip" '629b51e9944762bae73948171c65d09a79595cf4c771a82ebc003fbba5b24f51'
    if (Test-Path $usb) { Remove-Item $usb -Recurse -Force }
    Expand-Archive "$usb.zip" $usb
    $drv = "$usb\usbmmidd_v2"
    Remove-Item "$drv\Win32" -Recurse
    Remove-Item "$drv\deviceinstaller64.exe", "$drv\deviceinstaller.exe", "$drv\usbmmidd.bat"
    Copy-Item $drv "$stage\usbmmidd_v2" -Recurse

    $dll = Get-ChildItem "$Root\parts\$PartsTag\window" -Recurse -Filter WindowInjection.dll | Select-Object -First 1
    Copy-Item $dll.FullName $stage
    $res = Get-ChildItem "$App\flutter\build" -Recurse -Filter Runner.res | Select-Object -First 1
    if ($res) { Copy-Item $res.FullName "$App\libs\portable\Runner.res" -Force }

    $manifest = "$App\res\manifest.xml"
    $lines = [IO.File]::ReadAllLines($manifest)
    try {
        [IO.File]::WriteAllLines($manifest, [string[]]($lines | Where-Object { $_ -notmatch 'dpiAware' }))
        Push-Location "$App\libs\portable"
        Run $Python @('-m', 'pip', 'install', '-q', '--disable-pip-version-check', '-r', 'requirements.txt')
        Remove-Item "$App\target\release\rustdesk-portable-packer.exe" -ErrorAction SilentlyContinue
        Run $Python @('generate.py', '-f', '../../rustdesk/', '-o', '.', '-e', '../../rustdesk/rustdesk.exe')
    } finally {
        Pop-Location
        Run 'git.exe' @('-C', $App, 'checkout', '--', 'res/manifest.xml')
    }
    $version = [regex]::Match([IO.File]::ReadAllText("$App\src\scs.rs"), 'pub const VERSION: &str = "([0-9.]+)"').Groups[1].Value
    $commit = & git.exe -C $App rev-parse --short=7 HEAD
    $file = "$Out\ShaviyaniCourtsSupport-$version-$commit.exe"
    Copy-Item "$App\target\release\rustdesk-portable-packer.exe" $file -Force
    return $file
}

try {
    if (-not (Test-Path "$App\target") -and (Get-PSDrive C).Free -lt 30GB) {
        Say ('Only {0:N0} GB free on C:. The first build needs about 30 GB.' -f ((Get-PSDrive C).Free / 1GB)) 'Yellow'
        Read-Host 'Press Enter to go on anyway, or close this window to stop' | Out-Null
    }
    Say 'Checking the build programs'
    Install-Tools
    Confirm-DeveloperMode
    $vs = Find-VisualStudio
    $python = Find-Python
    Run 'rustup.exe' @('toolchain', 'install', $Rust, '--profile', 'minimal', '--component', 'rustfmt', '--no-self-update')
    Say 'Getting the newest code'
    Get-Source
    Get-Parts
    Set-Location $App
    Say 'Checking Flutter'
    Install-Clang
    Install-Flutter
    Say 'Checking the video and sound libraries (long the first time)'
    Install-Libraries $vs
    Say 'Compiling the app (the longest part)'
    Enter-VisualStudio $vs
    Build-App $python
    Say 'Making the installer'
    $file = @(Build-Installer $python)[-1]
    Say "DONE: $file" 'Green'
    Say "sha256 $((Get-FileHash $file -Algorithm SHA256).Hash.ToLower())" 'Green'
    $Log.Close()
    Start-Process explorer.exe "/select,`"$file`""
} catch {
    Say "STOPPED: $_" 'Red'
    $Log.Close()
    $tail = (Get-Content $LogFile -Tail 60) -join "`r`n"
    try { Set-Clipboard $tail; Write-Host 'The error text is copied. Paste it to Claude.' -ForegroundColor Yellow }
    catch { Write-Host "Send Claude the end of $LogFile" -ForegroundColor Yellow }
    exit 1
}
