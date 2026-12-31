param(
  [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Love,
  [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Version,
  [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Output
)

$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$Love = [IO.Path]::GetFullPath($Love)
$Output = [IO.Path]::GetFullPath($Output)
if ($Love -eq $Output) { throw "build_windows: output must differ from payload" }
if (-not (Test-Path -LiteralPath $Love -PathType Leaf)) { throw "build_windows: payload does not exist" }

$gitExe = Get-Command git -ErrorAction SilentlyContinue
$bashExe = $null
if ($gitExe) {
  $gitDir = Split-Path -Parent $gitExe.Source
  $candidates = @((Join-Path $gitDir "..\bin\bash.exe"), (Join-Path $gitDir "bash.exe"), (Join-Path $env:ProgramFiles "Git\bin\bash.exe"))
  foreach ($candidate in $candidates) {
    $resolvedCandidate = [IO.Path]::GetFullPath($candidate)
    if (Test-Path -LiteralPath $resolvedCandidate -PathType Leaf) { $bashExe = $resolvedCandidate; break }
  }
}
if (-not $bashExe) { throw "build_windows: Git for Windows (Git Bash) is required to resolve the verified runtime" }
$env:PORTEMON_REPO_ROOT = $repo
$runtimeKey = (& $bashExe -c 'scripts/runtime.sh key').Trim()
if ($LASTEXITCODE -ne 0 -or $runtimeKey -notmatch '^[0-9a-f]{64}$') { throw "build_windows: cannot resolve the current runtime identity" }
$assetKey = (& $bashExe -c 'scripts/runtime.sh asset-key').Trim()
if ($LASTEXITCODE -ne 0 -or $assetKey -notmatch '^[0-9a-f]{64}$') { throw "build_windows: cannot resolve the current asset contract identity" }
$identity = @'
from pathlib import Path
import hashlib
import re
import sys
import zipfile
sys.path.insert(0, str(Path("scripts").resolve()))
from pack_love import validate_identity
payload, wanted = Path(sys.argv[1]), sys.argv[2]
wanted_key, wanted_asset = sys.argv[3], sys.argv[4]
if wanted == "dev":
    raise SystemExit("build_windows: release version must be a complete semantic version")
with zipfile.ZipFile(payload) as archive:
    identity = archive.read("app/src/BuildInfo.lua").decode("utf-8")
    version = re.search(r'version\s*=\s*"([^"]+)"', identity)
    if version is None or version.group(1) != wanted:
        raise SystemExit("build_windows: payload identity does not match --version")
    validate_identity(version.group(1))
    if 'runtimeProtocol = 1' not in identity or f'runtimeInputDigest = "{wanted_key}"' not in identity or f'assetContractSourceDigest = "{wanted_asset}"' not in identity:
        raise SystemExit("build_windows: payload runtime identity does not match the verified runtime")
    if archive.testzip() is not None:
        raise SystemExit("build_windows: payload CRC verification failed")
print(hashlib.sha256(payload.read_bytes()).hexdigest())
'@ | python3 - $Love $Version $runtimeKey $assetKey
if ($LASTEXITCODE -ne 0) { throw "build_windows: payload validation failed" }
$payloadSha = $identity

$iconSource = Join-Path $repo "assets/branding/icon.png"
python3 (Join-Path $repo "scripts/packaging/app_icon.py") --validate-only --source $iconSource
if ($LASTEXITCODE -ne 0) { throw "build_windows: application icon source validation failed" }

$pins = Get-Content -Raw -LiteralPath (Join-Path $repo "scripts/packaging/pins.json") | ConvertFrom-Json
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Output) | Out-Null
$runtimeRootText = (& $bashExe -c 'scripts/runtime.sh ensure --target windows-x86_64').Trim()
if ($LASTEXITCODE -ne 0) { throw "build_windows: verified MSVC runtime resolution failed" }
$runtimeRootMsys = $runtimeRootText | Select-Object -First 1
$runtimeRoot = (& $bashExe -c 'cygpath -m -- "$0"' $runtimeRootMsys).Trim()
if ($LASTEXITCODE -ne 0) { throw "build_windows: cannot convert the runtime root to a Windows path" }
$runtimeExecutable = Join-Path $runtimeRoot "bin\love.exe"
$engine = Join-Path $runtimeRoot "bin"
if (-not (Test-Path -LiteralPath $runtimeExecutable -PathType Leaf)) {
  throw "build_windows: verified runtime omitted its GUI host executable"
}

$stage = Join-Path (Split-Path -Parent $Output) (".portemon-windows-" + [Guid]::NewGuid().ToString("N"))
$temporaryOutput = Join-Path $stage "release.zip"
New-Item -ItemType Directory -Path $stage | Out-Null
try {
  $product = Join-Path $stage "Portemon Nitro"
  New-Item -ItemType Directory -Path $product | Out-Null
  Get-ChildItem -LiteralPath $engine -File -Recurse |
    Where-Object { $_.Name -ne "love.exe" } |
    ForEach-Object {
      $relative = [IO.Path]::GetRelativePath($engine, $_.FullName)
      $destination = Join-Path $product $relative
      New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
      Copy-Item -LiteralPath $_.FullName -Destination $destination
    }
  $executable = Join-Path $product "Portemon Nitro.exe"
  Copy-Item -LiteralPath $runtimeExecutable -Destination $executable
  $stageIcon = Join-Path $stage "portemon.ico"
  python3 (Join-Path $repo "scripts/packaging/app_icon.py") --source $iconSource --platform windows --output $stageIcon
  if ($LASTEXITCODE -ne 0) { throw "build_windows: application icon generation failed" }
  foreach ($tool in @("git", "cmake")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "build_windows: required build tool is missing: $tool (install Git and CMake)" }
  }
  $rceditSource = Join-Path $stage "rcedit-src"
  $rceditBuild = Join-Path $stage "rcedit-build"
  git clone --no-checkout $pins.release_tools.rcedit.url $rceditSource
  if ($LASTEXITCODE -ne 0) { throw "build_windows: rcedit source checkout failed" }
  git -C $rceditSource fetch --depth 1 origin $pins.release_tools.rcedit.commit
  if ($LASTEXITCODE -ne 0) { throw "build_windows: rcedit pinned commit fetch failed" }
  git -C $rceditSource checkout --detach FETCH_HEAD
  if ($LASTEXITCODE -ne 0) { throw "build_windows: rcedit pinned commit checkout failed" }
  $rceditHead = (git -C $rceditSource rev-parse HEAD).Trim()
  if ($rceditHead -ne $pins.release_tools.rcedit.commit) { throw "build_windows: rcedit checkout identity mismatch" }
  cmake -S $rceditSource -B $rceditBuild -A x64
  if ($LASTEXITCODE -ne 0) { throw "build_windows: rcedit CMake configuration failed" }
  cmake --build $rceditBuild --config Release
  if ($LASTEXITCODE -ne 0) { throw "build_windows: rcedit build failed" }
  $rceditExe = Join-Path $rceditBuild "Release/rcedit.exe"
  if (-not (Test-Path -LiteralPath $rceditExe -PathType Leaf)) { throw "build_windows: rcedit build omitted its executable" }
  & $rceditExe $executable --set-icon $stageIcon
  if ($LASTEXITCODE -ne 0) { throw "build_windows: rcedit icon embedding failed" }
  $executableStream = [IO.File]::Open($executable, [IO.FileMode]::Append, [IO.FileAccess]::Write)
  $payloadStream = [IO.File]::OpenRead($Love)
  try {
    $payloadStream.CopyTo($executableStream)
    $executableStream.Flush()
  } finally {
    $payloadStream.Dispose()
    $executableStream.Dispose()
  }

  $nfd = Join-Path $stage "nfd"
  python3 (Join-Path $repo "scripts/packaging/build_nfd.py") --platform windows --arch x64 --output $nfd
  if ($LASTEXITCODE -ne 0) { throw "build_windows: NFDe build failed" }
  $native = Join-Path $product "app/native/windows/x64"
  New-Item -ItemType Directory -Force -Path $native | Out-Null
  Copy-Item -LiteralPath (Join-Path $nfd "nfd.dll") -Destination $native
  Copy-Item -LiteralPath (Join-Path $nfd "LICENSE") -Destination $native
  Copy-Item -LiteralPath (Join-Path $repo "LICENSE") -Destination $product
  Copy-Item -LiteralPath (Join-Path $repo "recomplauncher.json") -Destination $product

  $helperSource = Join-Path $repo "scripts/packaging/windows/update_helper.cpp"
  $helperExe = Join-Path $product "portemon-update.exe"
  & cl.exe /nologo /std:c++17 /EHsc /O2 /MT $helperSource User32.lib /Fe$helperExe
  if ($LASTEXITCODE -ne 0) { throw "build_windows: detached helper compilation failed" }
  if (-not (Test-Path -LiteralPath $helperExe -PathType Leaf)) { throw "build_windows: helper build omitted portemon-update.exe" }
  python3 (Join-Path $repo "scripts/packaging/windows/install_manifest.py") build --root $product --version $Version
  if ($LASTEXITCODE -ne 0) { throw "build_windows: install inventory generation failed" }
  if (-not (Test-Path -LiteralPath (Join-Path $product "portemon-install.tsv") -PathType Leaf)) { throw "build_windows: install inventory is missing" }

  $headers = & dumpbin /headers $executable 2>&1
  if ($LASTEXITCODE -ne 0 -or ($headers -join "`n") -notmatch "x64") { throw "build_windows: fused executable is not x64" }
  $verify = @'
from pathlib import Path
import hashlib
import sys
executable, payload, wanted = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
data = executable.read_bytes()
expected = payload.read_bytes()
if not expected or hashlib.sha256(expected).hexdigest() != wanted or not data.endswith(expected):
    raise SystemExit("build_windows: fused payload bytes differ")
'@ | python3 - $executable $Love $payloadSha
  if ($LASTEXITCODE -ne 0) { throw "build_windows: fused payload verification failed" }

  Compress-Archive -LiteralPath $product -DestinationPath $temporaryOutput -CompressionLevel Optimal
  python3 (Join-Path $repo "scripts/packaging/windows/install_manifest.py") verify --zip $temporaryOutput --version $Version
  if ($LASTEXITCODE -ne 0) { throw "build_windows: ZIP verification against the install inventory failed" }

  $smokeRoot = Join-Path $stage "smoke"
  $smokeInstall = Join-Path $smokeRoot "read-only-install"
  $smokeCwd = Join-Path $smokeRoot "unrelated-cwd"
  $smokeEnvironment = python3 (Join-Path $repo "scripts/packaging/smoke_environment.py") --platform windows --root $smokeRoot | ConvertFrom-Json
  if ($LASTEXITCODE -ne 0 -or $null -eq $smokeEnvironment) { throw "build_windows: smoke environment validation failed" }
  New-Item -ItemType Directory -Force -Path $smokeInstall, $smokeCwd, $smokeEnvironment.APPDATA, $smokeEnvironment.LOCALAPPDATA, $smokeEnvironment.USERPROFILE, $smokeEnvironment.PORTEMON_SAVE_DIR | Out-Null
  Expand-Archive -LiteralPath $temporaryOutput -DestinationPath $smokeInstall
  $smokeExe = Join-Path $smokeInstall "Portemon Nitro/Portemon Nitro.exe"
  $smokeOut = Join-Path $smokeRoot "stdout.log"
  $smokeErr = Join-Path $smokeRoot "stderr.log"
  $smokeVariableNames = @("APPDATA", "LOCALAPPDATA", "USERPROFILE", "PORTEMON_SAVE_DIR", "ALSOFT_DRIVERS", "PORTEMON_DISABLE_UPDATE_CHECK")
  $previousEnvironment = @{}
  foreach ($name in $smokeVariableNames) {
    $previousEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, "Process")
  }
  $smoke = $null
  try {
    foreach ($name in $smokeVariableNames) {
      Set-Item -Path "Env:$name" -Value $smokeEnvironment.$name
    }
    $smoke = Start-Process -FilePath $smokeExe -WorkingDirectory $smokeCwd -PassThru -RedirectStandardOutput $smokeOut -RedirectStandardError $smokeErr
    Start-Sleep -Seconds 5
    if ($smoke.HasExited) { throw "build_windows: packaged application exited during startup" }
    $diagnostics = (Get-Content -LiteralPath $smokeOut -ErrorAction SilentlyContinue) + (Get-Content -LiteralPath $smokeErr -ErrorAction SilentlyContinue)
    if (($diagnostics -join "`n") -match "(?i)Error:|stack traceback|boot\.lua") { throw "build_windows: packaged application reported a boot error" }
  } finally {
    try {
      if ($null -ne $smoke) {
        if (-not $smoke.HasExited) { Stop-Process -Id $smoke.Id -Force }
        $smoke.WaitForExit()
      }
    } finally {
      foreach ($name in $smokeVariableNames) {
        Set-Item -Path "Env:$name" -Value $previousEnvironment[$name]
      }
    }
  }

  python3 -c "import os, sys; os.replace(sys.argv[1], sys.argv[2])" $temporaryOutput $Output
  if ($LASTEXITCODE -ne 0) { throw "build_windows: cannot publish ZIP" }
  Write-Output "build_windows: wrote $Output (payload $payloadSha)"
} finally {
  Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
}
