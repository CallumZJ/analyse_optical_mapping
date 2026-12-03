# Set up the Python tools of the Reconstruction tab (Windows)
# Collin Snitchler
# 27.11.2026
# Makes or updates a conda environment from environment.yml (or, with
# -Locked, environment.lock.yml), adds pyCamSet from source and PuzzleBoard,
# and checks that they import. setup_python.sh is the same for macOS and Linux.
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup\setup_python.ps1 [options]
# Options:
#   -Name <env>             environment name (default om-analysis)
#   -Prefix <folder>        an environment at this path instead of a named one
#   -Locked                 the exact versions of environment.lock.yml
#   -Conda <conda.exe>      the conda (or mamba) to use; else CONDA_EXE, the
#                           PATH, then the usual install folders
#   -NoDownload             never download Miniforge when no conda is found
#   -PycamsetRef <ref>      pyCamSet commit or branch (or OM_PYCAMSET_REF)
#   -PycamsetSource <dir>   an existing pyCamSet source tree, installed with
#                           pip install -e (or OM_PYCAMSET_SOURCE); nothing is
#                           cloned
#   -PycamsetRepo <url>     the repository to clone (or OM_PYCAMSET_REPO)
#
# pyCamSet goes to "<environment>-tools\pyCamSet", the app's "pyCamSet checkout".
# Never changes base or an environment it did not make (.om-python-setup marker).
# The last line is machine-readable:
#   OM_PYTHON_SETUP_RESULT {"ok": true, "python": "...", "pycamset": "...", ...}
# The exit code is 0 on success and 1 on failure.
param(
    [string]$Name = 'om-analysis',
    [string]$Prefix = '',
    [switch]$Locked,
    [string]$Conda = '',
    [switch]$NoDownload,
    [string]$PycamsetRef = '',
    [string]$PycamsetSource = '',
    [string]$PycamsetRepo = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is far slower with its progress bar
Set-StrictMode -Version 2

# Default pyCamSet source: the development branch of the public repository
$DefaultPycamsetRepo = 'https://github.com/rlav440/pyCamSet'
$DefaultPycamsetRef = 'development'
# PuzzleBoard, the PuzzleBoardCube detector: not on PyPI; the commit of the
# environment environment.lock.yml was made from, as an archive (no git needed)
$PuzzleBoardUrl = 'https://github.com/PStelldinger/PuzzleBoard/archive/1d944a1b5cae1e8d519732106fed25c7b6a116a8.tar.gz'
$Marker = '.om-python-setup'

$RepoRoot = Split-Path -Parent $PSScriptRoot
$Result = [ordered]@{ ok = $false; python = ''; pycamset = ''; pycamset_commit = ''; env = ''; locked = [bool]$Locked; error = '' }

function Say([string]$Text) {
    [Console]::Out.WriteLine($Text)
    [Console]::Out.Flush()
}

function Finish([bool]$Ok, [string]$Why = '') {
    $Result.ok = $Ok
    $Result.error = $Why
    if (-not $Ok) { Say "Setup failed: $Why" }
    Say ('OM_PYTHON_SETUP_RESULT ' + (ConvertTo-Json -InputObject $Result -Compress))
    if ($Ok) { exit 0 } else { exit 1 }
}

# Any error not handled below still ends with the result line
trap {
    Finish $false ([string]$_.Exception.Message)
}

function Get-LineText($Item) {
    # A native program's stderr line arrives as an error record; its text is the target object
    if ($Item -is [System.Management.Automation.ErrorRecord]) {
        if ($Item.TargetObject -is [string]) { return $Item.TargetObject }
        return $Item.Exception.Message
    }
    return [string]$Item
}

function Invoke-Native([string]$Exe, [string[]]$Arguments, [string]$What) {
    # Runs a program, its output into this script's output; a non-zero exit stops the setup
    Say "> $What"
    # Continue here: Windows PowerShell turns a native program's stderr lines into errors under Stop
    $ErrorActionPreference = 'Continue'
    & $Exe @Arguments 2>&1 | ForEach-Object { Say (Get-LineText $_) }
    if ($LASTEXITCODE -ne 0) { Finish $false "$What failed (exit code $LASTEXITCODE); see the lines above." }
}

function Find-Conda {
    if ($Conda) {
        if (Test-Path -LiteralPath $Conda -PathType Leaf) { return (Resolve-Path -LiteralPath $Conda).Path }
        Finish $false "The conda given with -Conda was not found: $Conda"
    }
    if ($env:CONDA_EXE -and (Test-Path -LiteralPath $env:CONDA_EXE -PathType Leaf)) { return $env:CONDA_EXE }
    foreach ($n in @('conda.exe', 'mamba.exe')) {
        $c = Get-Command $n -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) { return $c.Source }
    }
    # conda on the PATH is often condabin\conda.bat; its conda.exe is in Scripts
    $bat = Get-Command 'conda.bat' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($bat) {
        $exe = Join-Path (Split-Path -Parent (Split-Path -Parent $bat.Source)) 'Scripts\conda.exe'
        if (Test-Path -LiteralPath $exe) { return $exe }
    }
    $roots = @()
    foreach ($base in @($env:USERPROFILE, $env:LOCALAPPDATA, $env:ProgramData)) {
        if (-not $base) { continue }
        foreach ($n in @('miniforge3', 'mambaforge', 'miniconda3', 'anaconda3')) { $roots += (Join-Path $base $n) }
    }
    foreach ($r in $roots) {
        $exe = Join-Path $r 'Scripts\conda.exe'
        if (Test-Path -LiteralPath $exe) { return $exe }
    }
    return ''
}

function Install-Miniforge {
    if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
        Finish $false "No conda was found, and Miniforge has no Windows installer for $($env:PROCESSOR_ARCHITECTURE). Install conda, then run this again."
    }
    $dest = Join-Path $env:USERPROFILE 'miniforge3'
    if (Test-Path -LiteralPath $dest) {
        Finish $false "No conda was found, but $dest exists. Remove it or pass -Conda, then run this again."
    }
    $file = 'Miniforge3-Windows-x86_64.exe'
    $url = "https://github.com/conda-forge/miniforge/releases/latest/download/$file"
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('om-miniforge-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $exe = Join-Path $tmp $file
        Say "No conda was found. Downloading Miniforge from $url"
        Invoke-WebRequest -Uri $url -OutFile $exe -UseBasicParsing
        Invoke-WebRequest -Uri "$url.sha256" -OutFile "$exe.sha256" -UseBasicParsing
        $want = ((Get-Content -LiteralPath "$exe.sha256" -Raw).Trim() -split '\s+')[0].ToLowerInvariant()
        $got = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($want -ne $got) { Finish $false "The Miniforge download does not match its published SHA-256; nothing was installed." }
        Say "Installing Miniforge into $dest (for this user only, not on the PATH)"
        # /D must be last and unquoted (NSIS)
        $p = Start-Process -FilePath $exe -ArgumentList "/InstallationType=JustMe /RegisterPython=0 /AddToPath=0 /S /D=$dest" -Wait -PassThru
        if ($p.ExitCode -ne 0) { Finish $false "The Miniforge installer stopped with exit code $($p.ExitCode)." }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    $c = Join-Path $dest 'Scripts\conda.exe'
    if (-not (Test-Path -LiteralPath $c)) { Finish $false "Miniforge was installed, but $c is missing." }
    return $c
}

# --- pyCamSet source choices: argument, then environment variable, then default
if (-not $PycamsetRef) { $PycamsetRef = $env:OM_PYCAMSET_REF }
if (-not $PycamsetRef) { $PycamsetRef = $DefaultPycamsetRef }
if (-not $PycamsetSource) { $PycamsetSource = $env:OM_PYCAMSET_SOURCE }
if (-not $PycamsetRepo) { $PycamsetRepo = $env:OM_PYCAMSET_REPO }
if (-not $PycamsetRepo) { $PycamsetRepo = $DefaultPycamsetRepo }

$EnvFile = Join-Path $RepoRoot ($(if ($Locked) { 'environment.lock.yml' } else { 'environment.yml' }))
if (-not (Test-Path -LiteralPath $EnvFile)) { Finish $false "$EnvFile is missing." }

# --- conda
$CondaExe = Find-Conda
if (-not $CondaExe) {
    if ($NoDownload) { Finish $false 'No conda or mamba was found (and -NoDownload was given). Install Miniforge, or pass -Conda.' }
    $CondaExe = Install-Miniforge
}
Say "Using $CondaExe"
$CondaRoot = Split-Path -Parent (Split-Path -Parent $CondaExe)

# --- the environment: its folder, and that it is ours to change
if ($Prefix) {
    $EnvDir = [IO.Path]::GetFullPath($Prefix)
    $Select = @('-p', $EnvDir)
} else {
    if ($Name -notmatch '^[A-Za-z0-9._-]+$') { Finish $false "Not a usable environment name: $Name" }
    if ($Name -eq 'base') { Finish $false 'The base environment is never changed; choose another -Name.' }
    $EnvDir = ''
    $ErrorActionPreference = 'Continue'
    $json = & $CondaExe info --json 2>$null | Out-String
    $ErrorActionPreference = 'Stop'
    if ($LASTEXITCODE -eq 0 -and $json) {
        $info = ConvertFrom-Json $json
        foreach ($e in @($info.envs)) {
            if ((Split-Path -Leaf $e) -eq $Name -and $e -ne $info.root_prefix) { $EnvDir = $e; break }
        }
        if (-not $EnvDir) {
            foreach ($d in @($info.envs_dirs)) {
                if (Test-Path -LiteralPath $d) { $EnvDir = Join-Path $d $Name; break }
            }
        }
    }
    if (-not $EnvDir) { $EnvDir = Join-Path $CondaRoot "envs\$Name" }
    $Select = @('-n', $Name)
}
if ([IO.Path]::GetFullPath($EnvDir).TrimEnd('\') -eq [IO.Path]::GetFullPath($CondaRoot).TrimEnd('\')) {
    Finish $false 'The base environment is never changed; choose another -Prefix.'
}
$Result.env = $EnvDir
# The marker is in the tools folder next to the environment, written before
# conda starts, so that a set-up stopped half-way is still known as ours
$ToolsDir = $EnvDir.TrimEnd('\') + '-tools'
$MarkerFile = Join-Path $ToolsDir $Marker
$Exists = Test-Path -LiteralPath (Join-Path $EnvDir 'conda-meta')
if ($Exists -and -not (Test-Path -LiteralPath $MarkerFile)) {
    Finish $false "$EnvDir is an environment this setup did not make; it is left alone. Choose another -Name or -Prefix."
}
if (-not $Exists -and (Test-Path -LiteralPath $EnvDir) -and (Get-ChildItem -LiteralPath $EnvDir -Force | Select-Object -First 1)) {
    Finish $false "$EnvDir exists and is not empty; choose another -Name or -Prefix."
}

# --- create or update it from the environment file
New-Item -ItemType Directory -Force -Path $ToolsDir | Out-Null
Set-Content -LiteralPath $MarkerFile -Value "Made by the analyse_optical_mapping setup (setup_python) with the environment $EnvDir; it may change that environment." -Encoding UTF8
if ($Exists) {
    Invoke-Native $CondaExe (@('env', 'update', '--quiet') + $Select + @('-f', $EnvFile)) "Updating the environment $EnvDir from $(Split-Path -Leaf $EnvFile)"
} else {
    Invoke-Native $CondaExe (@('env', 'create', '--quiet') + $Select + @('-f', $EnvFile)) "Creating the environment $EnvDir from $(Split-Path -Leaf $EnvFile)"
}
$Python = Join-Path $EnvDir 'python.exe'
if (-not (Test-Path -LiteralPath $Python)) { Finish $false "The environment has no python.exe: $Python" }
$Result.python = $Python

# --- pyCamSet: an existing tree, or one cloned next to the environment
$Pip = @('-m', 'pip', 'install', '--disable-pip-version-check')
if ($Locked) { $Pip += '--no-deps' }   # the lock file already holds every dependency, at its version
if ($PycamsetSource) {
    $Checkout = [IO.Path]::GetFullPath($PycamsetSource)
    if (-not (Test-Path -LiteralPath (Join-Path $Checkout 'pyCamSet') -PathType Container)) {
        Finish $false "OM_PYCAMSET_SOURCE / -PycamsetSource has no pyCamSet package folder: $Checkout"
    }
    Say "Using the pyCamSet source $Checkout"
} else {
    $Checkout = Join-Path $ToolsDir 'pyCamSet'
    Invoke-Native $Python @('-I', (Join-Path $PSScriptRoot 'om_pycamset_fetch.py'), '--dest', $Checkout, '--repo', $PycamsetRepo, '--ref', $PycamsetRef) "Fetching pyCamSet ($PycamsetRef)"
}
$Result.pycamset = $Checkout
Invoke-Native $Python ($Pip + @('-e', $Checkout)) 'Installing pyCamSet (pip install -e)'
Invoke-Native $Python @('-m', 'pip', 'install', '--disable-pip-version-check', '--no-deps', "puzzle_board @ $PuzzleBoardUrl") 'Installing PuzzleBoard'

# The commit, for the result line: git's, else the archive's record
$Commit = ''
$Git = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($Git -and (Test-Path -LiteralPath (Join-Path $Checkout '.git'))) {
    $ErrorActionPreference = 'Continue'
    $Commit = (& $Git.Source -C $Checkout rev-parse HEAD 2>$null | Out-String).Trim()
    $ErrorActionPreference = 'Stop'
}
if (-not $Commit -and (Test-Path -LiteralPath (Join-Path $Checkout 'PYCAMSET_COMMIT.txt'))) {
    $Commit = ((Get-Content -LiteralPath (Join-Path $Checkout 'PYCAMSET_COMMIT.txt') -TotalCount 1) | Out-String).Trim()
}
$Result.pycamset_commit = $Commit

# --- the import check, as the calibration imports pyCamSet (from the checkout)
Say '> Checking that the packages import'
$ErrorActionPreference = 'Continue'
$out = & $Python -I (Join-Path $PSScriptRoot 'om_python_check.py') --checkout $Checkout 2>&1
$code = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
$out | ForEach-Object { Say (Get-LineText $_) }
if ($code -ne 0) { Finish $false 'The import check failed; see the FAILED lines above.' }
Say "Ready: Python $Python, pyCamSet $Checkout"
Finish $true
