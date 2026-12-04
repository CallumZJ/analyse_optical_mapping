#!/usr/bin/env bash
# Set up the Python tools of the Reconstruction tab (macOS and Linux)
# Collin Snitchler
# 27.11.2026
# Makes or updates a conda environment from environment.yml (or, with
# --locked, environment.lock.yml), adds pyCamSet from source and PuzzleBoard,
# and checks that they import. setup_python.ps1 is the same for Windows.
#
# Usage:
#   bash setup/setup_python.sh [options]
# Options:
#   --name <env>             environment name (default om-analysis)
#   --prefix <folder>        an environment at this path instead of a named one
#   --locked                 the exact versions of environment.lock.yml
#   --conda <conda>          the conda (or mamba) to use; else CONDA_EXE, the
#                            PATH, then the usual install folders
#   --no-download            never download Miniforge when no conda is found
#   --pycamset-ref <ref>     pyCamSet commit or branch (or OM_PYCAMSET_REF)
#   --pycamset-source <dir>  an existing pyCamSet source tree, installed with
#                            pip install -e (or OM_PYCAMSET_SOURCE); nothing
#                            is cloned
#   --pycamset-repo <url>    the repository to clone (or OM_PYCAMSET_REPO)
#
# pyCamSet goes to "<environment>-tools/pyCamSet", the app's "pyCamSet checkout".
# Never changes base or an environment it did not make (.om-python-setup marker).
# The last line is machine-readable:
#   OM_PYTHON_SETUP_RESULT {"ok": true, "python": "...", "pycamset": "...", ...}
# The exit code is 0 on success and 1 on failure.

set -u

# Default pyCamSet source: the development branch of the public repository
DEFAULT_PYCAMSET_REPO='https://github.com/rlav440/pyCamSet'
DEFAULT_PYCAMSET_REF='development'
# PuzzleBoard, the PuzzleBoardCube detector: not on PyPI; the commit of the
# environment environment.lock.yml was made from, as an archive (no git needed)
PUZZLEBOARD_URL='https://github.com/PStelldinger/PuzzleBoard/archive/1d944a1b5cae1e8d519732106fed25c7b6a116a8.tar.gz'
MARKER='.om-python-setup'

NAME='om-analysis'
PREFIX=''
LOCKED=false
CONDA=''
NO_DOWNLOAD=false
PYCAMSET_REF=''
PYCAMSET_SOURCE=''
PYCAMSET_REPO=''

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(dirname "$SCRIPT_DIR")

R_PYTHON=''
R_PYCAMSET=''
R_COMMIT=''
R_ENV=''

say() {
    printf '%s\n' "$*"
}

json_str() {
    # a JSON string: backslashes and quotes escaped, control characters dropped
    local s=${1//\\/\\\\}
    s=${s//\"/\\\"}
    printf '"%s"' "$(printf '%s' "$s" | tr -d '\000-\037')"
}

finish() {
    local ok=$1 why=${2:-}
    [ "$ok" = true ] || say "Setup failed: $why"
    printf 'OM_PYTHON_SETUP_RESULT {"ok": %s, "python": %s, "pycamset": %s, "pycamset_commit": %s, "env": %s, "locked": %s, "error": %s}\n' \
        "$ok" "$(json_str "$R_PYTHON")" "$(json_str "$R_PYCAMSET")" "$(json_str "$R_COMMIT")" \
        "$(json_str "$R_ENV")" "$LOCKED" "$(json_str "$why")"
    if [ "$ok" = true ]; then exit 0; else exit 1; fi
}

run() {
    # run "what" cmd args...: the command's output into this script's output; a failure stops the setup
    local what=$1
    shift
    say "> $what"
    "$@" 2>&1
    local code=$?
    [ $code -eq 0 ] || finish false "$what failed (exit code $code); see the lines above."
}

need_value() {
    [ $# -ge 2 ] && [ -n "$2" ] || finish false "$1 needs a value."
}

while [ $# -gt 0 ]; do
    case $1 in
        --name) need_value "$@"; NAME=$2; shift 2 ;;
        --prefix) need_value "$@"; PREFIX=$2; shift 2 ;;
        --locked) LOCKED=true; shift ;;
        --conda) need_value "$@"; CONDA=$2; shift 2 ;;
        --no-download) NO_DOWNLOAD=true; shift ;;
        --pycamset-ref) need_value "$@"; PYCAMSET_REF=$2; shift 2 ;;
        --pycamset-source) need_value "$@"; PYCAMSET_SOURCE=$2; shift 2 ;;
        --pycamset-repo) need_value "$@"; PYCAMSET_REPO=$2; shift 2 ;;
        -h|--help) sed -n '2,33p' "$0"; exit 0 ;;
        *) finish false "Unknown option: $1 (see --help)" ;;
    esac
done

# --- pyCamSet source choices: argument, then environment variable, then default
[ -n "$PYCAMSET_REF" ] || PYCAMSET_REF=${OM_PYCAMSET_REF:-$DEFAULT_PYCAMSET_REF}
[ -n "$PYCAMSET_SOURCE" ] || PYCAMSET_SOURCE=${OM_PYCAMSET_SOURCE:-}
[ -n "$PYCAMSET_REPO" ] || PYCAMSET_REPO=${OM_PYCAMSET_REPO:-$DEFAULT_PYCAMSET_REPO}

if [ "$LOCKED" = true ]; then ENV_FILE="$REPO_ROOT/environment.lock.yml"; else ENV_FILE="$REPO_ROOT/environment.yml"; fi
[ -f "$ENV_FILE" ] || finish false "$ENV_FILE is missing."

find_conda() {
    # sets CONDA_BIN ('' when none is found)
    CONDA_BIN=''
    if [ -n "$CONDA" ]; then
        [ -x "$CONDA" ] || finish false "The conda given with --conda was not found: $CONDA"
        CONDA_BIN=$CONDA
        return
    fi
    if [ -n "${CONDA_EXE:-}" ] && [ -x "${CONDA_EXE}" ]; then CONDA_BIN=$CONDA_EXE; return; fi
    local c
    for c in conda mamba; do
        # a conda on the PATH may be the shell function conda init makes: take the program only
        c=$(type -P "$c" 2>/dev/null || true)
        if [ -n "$c" ]; then CONDA_BIN=$c; return; fi
    done
    local r
    for r in "$HOME/miniforge3" "$HOME/mambaforge" "$HOME/miniconda3" "$HOME/anaconda3"              "$HOME/opt/miniforge3" "$HOME/opt/miniconda3" "$HOME/opt/anaconda3"              /opt/miniforge3 /opt/miniconda3 /opt/anaconda3 /opt/conda              /opt/homebrew/Caskroom/miniforge/base /usr/local/Caskroom/miniforge/base; do
        if [ -x "$r/bin/conda" ]; then CONDA_BIN="$r/bin/conda"; return; fi
    done
}

download() {
    # download url file
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -o "$2" "$1"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -O "$2" "$1"
    else
        return 1
    fi
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

install_miniforge() {
    # installs Miniforge into ~/miniforge3 and sets CONDA_BIN to its conda
    local os arch dest file url tmp want got
    case $(uname -s) in
        Darwin) os=MacOSX ;;
        Linux) os=Linux ;;
        *) finish false "No conda was found, and this system ($(uname -s)) has no Miniforge installer here. Install conda, then run this again." ;;
    esac
    arch=$(uname -m)
    case $arch in
        x86_64|arm64|aarch64|ppc64le) ;;
        *) finish false "No conda was found, and Miniforge has no installer for $arch. Install conda, then run this again." ;;
    esac
    dest="$HOME/miniforge3"
    [ ! -e "$dest" ] || finish false "No conda was found, but $dest exists. Remove it or pass --conda, then run this again."
    file="Miniforge3-$os-$arch.sh"
    url="https://github.com/conda-forge/miniforge/releases/latest/download/$file"
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/om-miniforge.XXXXXX") || finish false 'Could not make a temporary folder.'
    say "No conda was found. Downloading Miniforge from $url"
    if ! download "$url" "$tmp/$file" || ! download "$url.sha256" "$tmp/$file.sha256"; then
        rm -rf "$tmp"
        finish false "Could not download $url (curl or wget is needed, and internet)."
    fi
    want=$(cut -d' ' -f1 < "$tmp/$file.sha256" | tr 'A-F' 'a-f')
    got=$(sha256_of "$tmp/$file")
    if [ -z "$want" ] || [ "$want" != "$got" ]; then
        rm -rf "$tmp"
        finish false 'The Miniforge download does not match its published SHA-256; nothing was installed.'
    fi
    say "Installing Miniforge into $dest (for this user only; your shell set-up is not changed)"
    # -b: batch mode, no questions and no change to the shell's start-up files
    if ! bash "$tmp/$file" -b -p "$dest" 2>&1; then
        rm -rf "$tmp"
        finish false 'The Miniforge installer failed; see the lines above.'
    fi
    rm -rf "$tmp"
    [ -x "$dest/bin/conda" ] || finish false "Miniforge was installed, but $dest/bin/conda is missing."
    CONDA_BIN="$dest/bin/conda"
}

# --- conda
find_conda
if [ -z "$CONDA_BIN" ]; then
    [ "$NO_DOWNLOAD" = false ] || finish false 'No conda or mamba was found (and --no-download was given). Install Miniforge, or pass --conda.'
    install_miniforge
fi
say "Using $CONDA_BIN"
CONDA_ROOT=$(cd "$(dirname "$CONDA_BIN")/.." && pwd -P)

# --- the environment: its folder, and that it is ours to change
abs_path() {
    # an absolute path, without needing the folder to exist
    case $1 in
        /*) printf '%s' "$1" ;;
        *) printf '%s/%s' "$(pwd -P)" "$1" ;;
    esac
}

if [ -n "$PREFIX" ]; then
    ENV_DIR=$(abs_path "$PREFIX")
    ENV_DIR=${ENV_DIR%/}
    SELECT=(-p "$ENV_DIR")
else
    case $NAME in
        ''|*[!A-Za-z0-9._-]*) finish false "Not a usable environment name: $NAME" ;;
    esac
    [ "$NAME" != base ] || finish false 'The base environment is never changed; choose another --name.'
    ENV_DIR=''
    # the folder conda would use: an existing environment of that name, else the first envs folder
    if info=$("$CONDA_BIN" info --json 2>/dev/null); then
        ENV_DIR=$(printf '%s' "$info" | "$CONDA_ROOT/bin/python" -I -c '
import json, os, sys
info = json.load(sys.stdin)
name = sys.argv[1]
hits = [e for e in info.get("envs", []) if os.path.basename(e) == name and e != info.get("root_prefix")]
dirs = [d for d in info.get("envs_dirs", []) if os.path.isdir(d)]
print(hits[0] if hits else (os.path.join(dirs[0], name) if dirs else ""))
' "$NAME" 2>/dev/null) || ENV_DIR=''
    fi
    [ -n "$ENV_DIR" ] || ENV_DIR="$CONDA_ROOT/envs/$NAME"
    SELECT=(-n "$NAME")
fi
if [ -d "$ENV_DIR" ] && [ "$(cd "$ENV_DIR" && pwd -P)" = "$CONDA_ROOT" ]; then
    finish false 'The base environment is never changed; choose another --prefix.'
fi
R_ENV=$ENV_DIR
# The marker is in the tools folder next to the environment, written before
# conda starts, so that a set-up stopped half-way is still known as ours
TOOLS_DIR="$ENV_DIR-tools"
MARKER_FILE="$TOOLS_DIR/$MARKER"
EXISTS=false
[ -d "$ENV_DIR/conda-meta" ] && EXISTS=true
if [ "$EXISTS" = true ] && [ ! -f "$MARKER_FILE" ]; then
    finish false "$ENV_DIR is an environment this setup did not make; it is left alone. Choose another --name or --prefix."
fi
if [ "$EXISTS" = false ] && [ -d "$ENV_DIR" ] && [ -n "$(ls -A "$ENV_DIR" 2>/dev/null)" ]; then
    finish false "$ENV_DIR exists and is not empty; choose another --name or --prefix."
fi

# --- create or update it from the environment file
mkdir -p "$TOOLS_DIR" || finish false "Could not make $TOOLS_DIR."
printf '%s\n' "Made by the analyse_optical_mapping setup (setup_python) with the environment $ENV_DIR; it may change that environment." > "$MARKER_FILE"
if [ "$EXISTS" = true ]; then
    run "Updating the environment $ENV_DIR from $(basename "$ENV_FILE")" \
        "$CONDA_BIN" env update --quiet "${SELECT[@]}" -f "$ENV_FILE"
else
    run "Creating the environment $ENV_DIR from $(basename "$ENV_FILE")" \
        "$CONDA_BIN" env create --quiet "${SELECT[@]}" -f "$ENV_FILE"
fi
PYTHON="$ENV_DIR/bin/python"
[ -x "$PYTHON" ] || finish false "The environment has no bin/python: $PYTHON"
R_PYTHON=$PYTHON

# --- pyCamSet: an existing tree, or one cloned next to the environment
PIP=("$PYTHON" -m pip install --disable-pip-version-check)
# the lock file already holds every dependency, at its version
[ "$LOCKED" = false ] || PIP+=(--no-deps)
if [ -n "$PYCAMSET_SOURCE" ]; then
    CHECKOUT=$(abs_path "$PYCAMSET_SOURCE")
    [ -d "$CHECKOUT/pyCamSet" ] || finish false "OM_PYCAMSET_SOURCE / --pycamset-source has no pyCamSet package folder: $CHECKOUT"
    say "Using the pyCamSet source $CHECKOUT"
else
    CHECKOUT="$TOOLS_DIR/pyCamSet"
    run "Fetching pyCamSet ($PYCAMSET_REF)" "$PYTHON" -I "$SCRIPT_DIR/om_pycamset_fetch.py" \
        --dest "$CHECKOUT" --repo "$PYCAMSET_REPO" --ref "$PYCAMSET_REF"
fi
R_PYCAMSET=$CHECKOUT
run 'Installing pyCamSet (pip install -e)' "${PIP[@]}" -e "$CHECKOUT"
run 'Installing PuzzleBoard' "$PYTHON" -m pip install --disable-pip-version-check --no-deps "puzzle_board @ $PUZZLEBOARD_URL"

# The commit, for the result line: git's, else the archive's record
if command -v git >/dev/null 2>&1 && [ -e "$CHECKOUT/.git" ]; then
    R_COMMIT=$(git -C "$CHECKOUT" rev-parse HEAD 2>/dev/null || true)
fi
if [ -z "$R_COMMIT" ] && [ -f "$CHECKOUT/PYCAMSET_COMMIT.txt" ]; then
    R_COMMIT=$(head -n 1 "$CHECKOUT/PYCAMSET_COMMIT.txt")
fi

# --- the import check, as the calibration imports pyCamSet (from the checkout)
say '> Checking that the packages import'
if ! "$PYTHON" -I "$SCRIPT_DIR/om_python_check.py" --checkout "$CHECKOUT" 2>&1; then
    finish false 'The import check failed; see the FAILED lines above.'
fi
say "Ready: Python $PYTHON, pyCamSet $CHECKOUT"
finish true
