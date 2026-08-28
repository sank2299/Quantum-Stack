#!/bin/bash
# =============================================================================
# Quantum Stack Installer — Strict "Defaults/PyPI First" Logic
# Installs 16 quantum computing frameworks via isolated Conda environments,
# registers each as a JupyterHub kernel, and creates Lmod module files.
#
# LOGIC: Uses ONLY the 'defaults' channel for base environments.
#        conda-forge is completely disabled.
#        INSTALLATION executed strictly via the 'admin' user.
#
# Usage:
#   sudo bash install_quantum_stack.sh 2>&1 | tee /home/apps/logs/master.log
# =============================================================================

set -eo pipefail

# ── Paths ─────────────────────────────────────────────────────────────────────
CONDA_DIR="/home/apps/miniconda"
CONDA_BIN="$CONDA_DIR/bin/conda"
ENVS_DIR="$CONDA_DIR/envs"
MODULEFILES_DIR="/home/apps/modulefiles"
LOG_DIR="/home/apps/logs"
SUMMARY_LOG="$LOG_DIR/quantum_stack_install.log"
MINICONDA_INSTALLER="/tmp/Miniconda3-latest-Linux-x86_64.sh"
MINICONDA_URL="https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-x86_64.sh"

# ── Colors ────────────────────────────────────────────────────────────────────
R='\033[0;31m'; G='\033[0;32m'; Y='\033[1;33m'
C='\033[0;36m'; W='\033[1;37m'; D='\033[2m'; NC='\033[0m'

# ── Logging ───────────────────────────────────────────────────────────────────
# Create base directories early so logging works
mkdir -p "$LOG_DIR" /home/apps/modulefiles

log()      { local msg="[$(date '+%H:%M:%S')] $*"
             echo -e "${W}${msg}${NC}" | tee -a "$SUMMARY_LOG"; }
log_ok()   { echo -e "  ${G}✔${NC}  $*" | tee -a "$SUMMARY_LOG"; }
log_skip() { echo -e "  ${D}⊘${NC}  $*" | tee -a "$SUMMARY_LOG"; }
log_err()  { echo -e "  ${R}✘${NC}  $*" | tee -a "$SUMMARY_LOG"; }
log_warn() { echo -e "  ${Y}⚠${NC}  $*" | tee -a "$SUMMARY_LOG"; }

section() {
    echo "" | tee -a "$SUMMARY_LOG"
    echo -e "${C}════════════════════════════════════════════════════════${NC}" | tee -a "$SUMMARY_LOG"
    echo -e "${C}  $*${NC}" | tee -a "$SUMMARY_LOG"
    echo -e "${C}════════════════════════════════════════════════════════${NC}" | tee -a "$SUMMARY_LOG"
}

run_cmd() {
    local logfile="$1"; shift
    echo -e "  ${D}▶ $*${NC}" | tee -a "$logfile"
    "$@" 2>&1 | tee -a "$logfile"
    return "${PIPESTATUS[0]}"
}

log "=== Quantum Stack Installer (Strict Defaults / Admin Exec) — $(date) ==="
log "  Log dir : $LOG_DIR"
log "  Envs dir: $ENVS_DIR"
[[ $EUID -ne 0 ]] && { log_err "Run as root: sudo bash $0"; exit 1; }

# =============================================================================
# PHASE 0 — System dependencies & User Setup
# =============================================================================
section "PHASE 0: System Dependencies & User Setup"

# Create admin user
if id "admin" &>/dev/null; then
    log_skip "User 'admin' already exists"
else
    log "Creating 'admin' user..."
    run_cmd "$SUMMARY_LOG" useradd -m admin
    log_ok "'admin' user created"
fi

# Ensure admin owns the /home/apps base directory for installation
chown -R admin:admin /home/apps

# Prevent Python multiprocessing permission crashes
cd /home/apps

log "Installing epel-release..."
run_cmd "$SUMMARY_LOG" dnf install -y epel-release

log "Installing build tools and system packages..."
run_cmd "$SUMMARY_LOG" dnf install -y \
    Lmod wget git cmake make gcc gcc-c++ ninja-build \
    openssl-devel libffi-devel bzip2 which sudo
log_ok "System packages installed"

export MODULEPATH="${MODULEPATH:-}"
if [[ -f /etc/profile.d/modules.sh ]]; then
    set +e; source /etc/profile.d/modules.sh 2>/dev/null || true; set -e
    log_ok "Lmod sourced"
else
    log_warn "Lmod init not found"
fi

if [[ ! -f /etc/profile.d/custom_modules.sh ]]; then
    cat > /etc/profile.d/custom_modules.sh << 'MODEOF'
export MODULEPATH="/home/apps/modulefiles${MODULEPATH:+:$MODULEPATH}"
MODEOF
    log_ok "Created /etc/profile.d/custom_modules.sh"
else
    log_skip "custom_modules.sh already exists"
fi
export MODULEPATH="/home/apps/modulefiles${MODULEPATH:+:$MODULEPATH}"

# =============================================================================
# PHASE 1 — Miniconda (Installed as admin)
# =============================================================================
section "PHASE 1: Miniconda"

if [[ -f "$CONDA_BIN" ]]; then
    log_skip "Miniconda already installed at $CONDA_DIR"
else
    if [[ ! -f "$MINICONDA_INSTALLER" ]]; then
        log "Downloading Miniconda..."
        run_cmd "$SUMMARY_LOG" wget --progress=bar:force \
            "$MINICONDA_URL" -O "$MINICONDA_INSTALLER"
        log_ok "Miniconda installer downloaded"
    fi

    chmod +x "$MINICONDA_INSTALLER"
    
    log "Running Miniconda installer as 'admin'..."
    run_cmd "$SUMMARY_LOG" sudo -u admin bash "$MINICONDA_INSTALLER" -b -p "$CONDA_DIR"
    log_ok "Miniconda installed at $CONDA_DIR by admin"

    chmod -R 755 "$CONDA_DIR"
fi

# Ensure ToS is accepted on every run
log "Ensuring Conda Terms of Service are accepted as 'admin'..."
# Accept for main
sudo -u admin "$CONDA_BIN" tos accept --override-channels \
    --channel https://repo.anaconda.com/pkgs/main 2>&1 | tee -a "$SUMMARY_LOG" || true
# Accept for r (Required by newer Conda solves)
sudo -u admin "$CONDA_BIN" tos accept --override-channels \
    --channel https://repo.anaconda.com/pkgs/r 2>&1 | tee -a "$SUMMARY_LOG" || true
log_ok "Conda ToS verified"

source "$CONDA_DIR/bin/activate"

# =============================================================================
# Helper functions (Modified for sudo -u admin execution)
# =============================================================================

create_env() {
    local env_name="$1"; local py_ver="$2"; shift 2
    local env_path="$ENVS_DIR/$env_name"
    local logfile="$LOG_DIR/${env_name}.log"
    touch "$logfile" && chown admin:admin "$logfile"

    if [[ -d "$env_path" ]]; then
        if [[ ! -x "$env_path/bin/pip" ]]; then
            log_warn "Env $env_name exists but pip is missing (broken env) — removing and recreating..."
            rm -rf "$env_path"
        else
            log_skip "Conda env already exists and is healthy: $env_name"
            return 0
        fi
    fi

    local pkgs=(); local skip_next=0
    for arg in "$@"; do
        [[ $skip_next -eq 1 ]] && { skip_next=0; continue; }
        [[ "$arg" == "-c" || "$arg" == "--channel" ]] && { skip_next=1; continue; }
        pkgs+=("$arg")
    done

    log "Creating conda env as admin: $env_name  python=$py_ver  extras=[${pkgs[*]:-none}]"
    
    sudo -u admin "$CONDA_BIN" create --prefix "$env_path" \
        -c defaults --override-channels \
        python="$py_ver" ipykernel pip "${pkgs[@]:-}" -y \
        2>&1 | tee -a "$logfile" \
        && log_ok "Env created: $env_name" \
        || { log_err "Env creation failed: $env_name"; return 1; }

    chmod -R 755 "$env_path"
}

pip_install() {
    local env_name="$1"; shift
    local pip="$ENVS_DIR/$env_name/bin/pip"
    local logfile="$LOG_DIR/${env_name}.log"

    log "pip install [$env_name] as admin: $*"
    sudo -u admin "$pip" install --upgrade pip 2>&1 | tee -a "$logfile"
    sudo -u admin "$pip" install "$@" 2>&1 | tee -a "$logfile" \
        && log_ok "pip installed: $*" \
        || { log_err "pip install failed in $env_name: $*"; return 1; }
}

get_version() {
    sudo -u admin "$ENVS_DIR/$1/bin/python" -c "$2" 2>/dev/null || echo "unknown"
}

register_kernel() {
    local env_name="$1"; local kname="$2"; local dname="$3"
    local logfile="$LOG_DIR/${env_name}.log"

    if [[ -d "/usr/local/share/jupyter/kernels/$kname" ]]; then
        log_skip "Kernel already registered: $kname"
        return 0
    fi
    log "Registering JupyterHub kernel (requires root): $dname"
    # Runs as root intentionally to write to /usr/local
    "$ENVS_DIR/$env_name/bin/python" -m ipykernel install \
        --name "$kname" \
        --display-name "$dname (Environment)" \
        --prefix=/usr/local \
        2>&1 | tee -a "$logfile" \
        && log_ok "Kernel registered: $dname" \
        || log_warn "Kernel registration failed: $kname"
}

write_module() {
    local env_name="$1"; local app_name="$2"
    local version="$3";  local mod_dir="$MODULEFILES_DIR/$4"
    mkdir -p "$mod_dir"
    local lua_file="$mod_dir/${version}.lua"
    if [[ -f "$lua_file" ]]; then
        log_skip "Module file already exists: $lua_file"
        return 0
    fi
    local prefix="$ENVS_DIR/$env_name"
    
    # Writes modulefile as root, but gives read access to all users
    cat > "$lua_file" << LUAEOF
help([[ Loads the Conda environment for ${app_name}. ]])
whatis("Name: ${app_name}")
whatis("Version: ${version}")

local prefix = "${prefix}"

setenv("CONDA_PREFIX",      prefix)
setenv("CONDA_DEFAULT_ENV", "${env_name}")

prepend_path("PATH",            pathJoin(prefix, "bin"))
prepend_path("LD_LIBRARY_PATH", pathJoin(prefix, "lib"))
prepend_path("LD_LIBRARY_PATH", pathJoin(prefix, "lib64"))
prepend_path("CPATH",           pathJoin(prefix, "include"))
LUAEOF
    chmod -R a+rX "$MODULEFILES_DIR"
    log_ok "Module file written: $lua_file"
}

# =============================================================================
# PHASE 2 — Install each framework
# =============================================================================

# ── 1. PennyLane ──────────────────────────────────────────────────────────────
section "1/16  PennyLane"
ENV="pennylane_env"
create_env "$ENV" "3.11"
pip_install "$ENV" pennylane
VER=$(get_version "$ENV" "import pennylane; print(pennylane.__version__)")
log_ok "PennyLane version: $VER"
register_kernel "$ENV" "pennylane" "PennyLane"
write_module "$ENV" "PennyLane" "$VER" "pennylane"

# ── 2. Qiskit ─────────────────────────────────────────────────────────────────
section "2/16  Qiskit"
ENV="qiskit_env"
create_env "$ENV" "3.11"
pip_install "$ENV" qiskit qiskit-aer qiskit-ibm-runtime
VER=$(get_version "$ENV" "import qiskit; print(qiskit.__version__)")
log_ok "Qiskit version: $VER"
register_kernel "$ENV" "qiskit" "Qiskit"
write_module "$ENV" "Qiskit" "$VER" "qiskit"

# ── 3. QCircuits ──────────────────────────────────────────────────────────────
section "3/16  QCircuits"
ENV="qcircuits_env"
create_env "$ENV" "3.11"
pip_install "$ENV" QCircuits
VER=$(get_version "$ENV" "import qcircuits; print(qcircuits.__version__)")
log_ok "QCircuits version: $VER"
register_kernel "$ENV" "qcircuits" "QCircuits"
write_module "$ENV" "QCircuits" "$VER" "qcircuits"

# ── 4. QuEST ──────────────────────────────────────────────────────────────────
section "4/16  QuEST"
ENV="quest_env"
create_env "$ENV" "3.11" cmake make gcc_linux-64 gxx_linux-64
# CORRECTION: Added NumPy < 2.0 pin to prevent C-extension binary incompatibility
pip_install "$ENV" "numpy<2.0" pyquest
VER=$(get_version "$ENV" "import pyquest; print(pyquest.__version__)")
log_ok "QuEST version: $VER"
register_kernel "$ENV" "quest" "QuEST"
write_module "$ENV" "QuEST" "$VER" "quest"

# ── 5. TensorFlow Quantum ─────────────────────────────────────────────────────
section "5/16  TensorFlow Quantum"
ENV="tensorflowQ_env"
create_env "$ENV" "3.11"
pip_install "$ENV" "tensorflow==2.18.1"
pip_install "$ENV" tensorflow-quantum
VER=$(get_version "$ENV" "import tensorflow_quantum as tfq; print(tfq.__version__)")
log_ok "TensorFlow Quantum version: $VER"
register_kernel "$ENV" "tensorflowQ" "TensorFlow Quantum"
write_module "$ENV" "TensorFlow-Quantum" "$VER" "tensorflowQ"

# ── 6. Perceval ───────────────────────────────────────────────────────────────
section "6/16  Perceval"
ENV="perceval_env"
create_env "$ENV" "3.11"
pip_install "$ENV" perceval-quandela "perceval-interop[qiskit,qutip]"
VER=$(get_version "$ENV" "import perceval; print(perceval.__version__)")
log_ok "Perceval version: $VER"
register_kernel "$ENV" "perceval" "Perceval"
write_module "$ENV" "Perceval" "$VER" "perceval"

# ── 7. Munich Quantum Toolkit ─────────────────────────────────────────────────
section "7/16  Munich Quantum Toolkit"
ENV="MunichQuantumT_env"
create_env "$ENV" "3.11"
pip_install "$ENV" mqt.ddsim mqt.qmap mqt.qcec
VER=$(get_version "$ENV" "import mqt.ddsim as m; print(m.__version__)")
log_ok "MQT version: $VER"
register_kernel "$ENV" "mqt" "Munich Quantum Toolkit"
write_module "$ENV" "MunichQuantumToolkit" "$VER" "mqt"

# ── 8. liboqs (build from source) ─────────────────────────────────────────────
section "8/16  liboqs"
ENV="oqs_env"
create_env "$ENV" "3.11" cmake ninja gcc_linux-64 gxx_linux-64
LIBOQS_SRC="/tmp/liboqs"
ENV_PREFIX="$ENVS_DIR/$ENV"
LIBOQS_LOG="$LOG_DIR/${ENV}.log"

if [[ ! -d "$LIBOQS_SRC" ]]; then
    log "Cloning liboqs from GitHub as admin..."
    run_cmd "$LIBOQS_LOG" sudo -u admin git clone -b main \
        https://github.com/open-quantum-safe/liboqs.git "$LIBOQS_SRC"
else
    log_skip "liboqs source already at $LIBOQS_SRC"
    chown -R admin:admin "$LIBOQS_SRC"
fi

sudo -u admin mkdir -p "$LIBOQS_SRC/build"

log "Running cmake configure as admin..."
run_cmd "$LIBOQS_LOG" sudo -u admin cmake -S "$LIBOQS_SRC" -B "$LIBOQS_SRC/build" \
    -DCMAKE_INSTALL_PREFIX="$ENV_PREFIX" \
    -DOQS_USE_OPENSSL=ON \
    -DBUILD_SHARED_LIBS=ON

log "Building liboqs (make -j$(nproc)) as admin..."
run_cmd "$LIBOQS_LOG" sudo -u admin make -C "$LIBOQS_SRC/build" -j"$(nproc)"

log "Installing liboqs as admin..."
run_cmd "$LIBOQS_LOG" sudo -u admin make -C "$LIBOQS_SRC/build" install \
    && log_ok "liboqs built and installed" \
    || log_warn "liboqs build failed — see $LIBOQS_LOG"

VER=$(grep -m1 "project.*VERSION" "$LIBOQS_SRC/CMakeLists.txt" \
    | grep -oP '\d+\.\d+\.\d+' || echo "main")
log_ok "liboqs version: $VER"
register_kernel "$ENV" "oqs" "liboqs"
write_module "$ENV" "liboqs" "$VER" "oqs"

# ── 9. Bloch Sphere ───────────────────────────────────────────────────────────
section "9/16  Bloch Sphere"
ENV="bloch_env"
create_env "$ENV" "3.11" numpy scipy matplotlib
pip_install "$ENV" qutip "qiskit[visualization]" pylatexenc
VER=$(get_version "$ENV" "import qutip; print(qutip.__version__)")
log_ok "Bloch/QuTiP version: $VER"
register_kernel "$ENV" "bloch" "Bloch Sphere"
write_module "$ENV" "BlochSphere" "$VER" "bloch"

# ── 10. Cirq ──────────────────────────────────────────────────────────────────
section "10/16  Cirq"
ENV="cirq_env"
create_env "$ENV" "3.11"
pip_install "$ENV" cirq "cirq-core[contrib]"
VER=$(get_version "$ENV" "import cirq; print(cirq.__version__)")
log_ok "Cirq version: $VER"
register_kernel "$ENV" "cirq" "Cirq"
write_module "$ENV" "Cirq" "$VER" "cirq"

# ── 11. Qulacs ────────────────────────────────────────────────────────────────
section "11/16  Qulacs"
ENV="qulacs_env"
create_env "$ENV" "3.10"
pip_install "$ENV" qulacs
VER=$(get_version "$ENV" "import qulacs; print(qulacs.__version__)")
HEALTH=$(get_version "$ENV" "from qulacs import QuantumCircuit; print('Qulacs OK')")
log_ok "Qulacs version: $VER | Health: $HEALTH"
register_kernel "$ENV" "qulacs" "Qulacs"
write_module "$ENV" "Qulacs" "$VER" "qulacs"

# ── 12. Strawberry Fields ─────────────────────────────────────────────────────
section "12/16  Strawberry Fields"
ENV="strawberryfd_env"
create_env "$ENV" "3.11"
# CORRECTION: Added setuptools and pinned dependencies to prevent import crashes
pip_install "$ENV" "setuptools<70.0.0" "numpy<2.0" "scipy<1.13" "networkx<3.0" strawberryfields matplotlib
VER=$(get_version "$ENV" "import strawberryfields as sf; print(sf.__version__)")
log_ok "Strawberry Fields version: $VER"
register_kernel "$ENV" "strawberryfields" "Strawberry Fields"
write_module "$ENV" "StrawberryFields" "$VER" "strawberryfields"

# ── 13. QuTiP + QIP ───────────────────────────────────────────────────────────
section "13/16  QuTiP + QIP"
ENV="qutip_env"
create_env "$ENV" "3.11"
pip_install "$ENV" qutip-qip qutip-jax matplotlib scipy
VER=$(get_version "$ENV" "import qutip; print(qutip.__version__)")
log_ok "QuTiP version: $VER"
register_kernel "$ENV" "qutip" "QuTiP + QIP"
write_module "$ENV" "QuTiP-QIP" "$VER" "qutip"

# ── 14. OpenFermion + PySCF ───────────────────────────────────────────────────
section "14/16  OpenFermion + PySCF"
ENV="openfermion_env"
create_env "$ENV" "3.11"
pip_install "$ENV" openfermion openfermioncirq openfermionpyscf pyscf matplotlib
VER=$(get_version "$ENV" "import openfermion; print(openfermion.__version__)")
log_ok "OpenFermion version: $VER"
register_kernel "$ENV" "openfermion" "OpenFermion + PySCF"
write_module "$ENV" "OpenFermion-PySCF" "$VER" "openfermion"

# ── 15. Mitiq ─────────────────────────────────────────────────────────────────
section "15/16  Mitiq"
ENV="mitiq_env"
create_env "$ENV" "3.11"
pip_install "$ENV" mitiq qiskit cirq matplotlib
VER=$(get_version "$ENV" "import mitiq; print(mitiq.__version__)")
log_ok "Mitiq version: $VER"
register_kernel "$ENV" "mitiq" "Mitiq"
write_module "$ENV" "Mitiq" "$VER" "mitiq"

# ── 16. NVIDIA CUDA-Q ─────────────────────────────────────────────────────────
section "16/16  NVIDIA CUDA-Q"
ENV="cudaq_env"
create_env "$ENV" "3.11"
pip_install "$ENV" cudaq
VER_RAW=$(get_version "$ENV" "import cudaq; print(cudaq.__version__)")
# cudaq.__version__ returns a full descriptive string (e.g. "CUDA-Q Version
# 0.15.1 (https://...)") instead of a plain semver, which breaks write_module
# since it uses $VER as a filename. Extract just the numeric version here.
VER=$(echo "$VER_RAW" | grep -oP '\d+\.\d+(\.\d+)?' | head -1)
[[ -z "$VER" ]] && VER="unknown"
log_ok "CUDA-Q version: $VER_RAW"
register_kernel "$ENV" "cudaq" "NVIDIA CUDA-Q"
write_module "$ENV" "NVIDIA-CUDA-Q" "$VER" "cudaq"

# =============================================================================
# PHASE 2.5 — Custom Kernel Logos (pulled from GitHub repo)
#
# After all kernels above are created, this phase:
#   1) Clones/updates the GitHub repo containing the custom logo set
#   2) Discovers which Jupyter kernels are actually installed on this system
#      (via `jupyter kernelspec list`, falling back to scanning the kernels
#      dir / conda envs dir)
#   3) For each discovered kernel that matches a known application, replaces
#      its logo-32x32.png / logo-64x64.png / logo-svg.svg with the ones from
#      the repo's Misc/images/<App>/ folder
# =============================================================================
section "PHASE 2.5: Custom Kernel Logos (GitHub)"

# ── Logo feature config (self-contained; overridable via env vars) ──────────
GITHUB_REPO="${GITHUB_REPO:-}"                    # e.g. "myorg/quantum-branding" or full URL
GITHUB_BRANCH="${GITHUB_BRANCH:-main}"
GITHUB_TOKEN="${GITHUB_TOKEN:-}"                  # only needed for private repos
IMAGES_REPO_SUBDIR="${IMAGES_REPO_SUBDIR:-Misc/images}"
LOGO_CLONE_DIR="/tmp/quantum_stack_logos"
KERNELS_BASE_DIR="/usr/local/share/jupyter/kernels"
SKIP_LOGOS="${SKIP_LOGOS:-0}"                     # set to 1 to bypass this phase entirely

# Maps each Jupyter kernel name (as used above in register_kernel) to its
# image folder under $IMAGES_REPO_SUBDIR in the logo repo.
declare -A LOGO_MAP=(
    [pennylane]="Pennylane"
    [qiskit]="Qiskit"
    [qcircuits]="Qcircuit"
    [quest]="Quest"
    [tensorflowQ]="TensorFlowQ"
    [perceval]="Perceval"
    [mqt]="MQT"
    [oqs]="Liboqs"
    [bloch]="Blochsphere"
    [cirq]="Criq"
    [qulacs]="Qulacs"
    [strawberryfields]="Strawberryfields"
    [qutip]="Qutip-QIP"
    [openfermion]="Openfermion"
    [mitiq]="Mitiq"
    [cudaq]="CudaQ"
)

# Asks for GitHub repo details if not already supplied via env vars.
# Non-interactive (no TTY) shells without GITHUB_REPO set will skip cleanly.
prompt_github_details() {
    if [[ "$SKIP_LOGOS" == "1" ]]; then
        log_skip "SKIP_LOGOS=1 — custom kernel logos disabled"
        return 0
    fi

    if [[ ! -t 0 ]]; then
        if [[ -z "$GITHUB_REPO" ]]; then
            log_warn "No TTY and GITHUB_REPO not set — skipping custom kernel logos"
            SKIP_LOGOS=1
        fi
        return 0
    fi

    if [[ -z "$GITHUB_REPO" ]]; then
        echo ""
        read -rp "  GitHub repo for kernel logos (owner/repo or full URL, blank to skip): " GITHUB_REPO
        if [[ -z "$GITHUB_REPO" ]]; then
            log_skip "No repo given — kernels will keep their current logos"
            SKIP_LOGOS=1
            return 0
        fi
    fi

    read -rp "  Branch [$GITHUB_BRANCH]: " _branch_in
    GITHUB_BRANCH="${_branch_in:-$GITHUB_BRANCH}"

    if [[ -z "$GITHUB_TOKEN" ]]; then
        read -rp "  Private repo token (leave blank if public): " -rs GITHUB_TOKEN
        echo ""
    fi

    read -rp "  Path to images inside repo [$IMAGES_REPO_SUBDIR]: " _subdir_in
    IMAGES_REPO_SUBDIR="${_subdir_in:-$IMAGES_REPO_SUBDIR}"

    log_ok "Logo repo configured: $GITHUB_REPO (branch: $GITHUB_BRANCH, path: $IMAGES_REPO_SUBDIR)"
}

# Normalizes "owner/repo" or a full URL into a clone URL, embedding a token
# for private-repo auth without ever printing it to the log.
build_clone_url() {
    local repo="$1" token="$2" url
    if [[ "$repo" =~ ^https?:// ]]; then
        url="$repo"
    elif [[ "$repo" =~ ^git@ ]]; then
        echo "$repo"
        return 0
    else
        url="https://github.com/${repo}.git"
    fi
    if [[ -n "$token" ]]; then
        url="${url/https:\/\//https:\/\/${token}@}"
    fi
    echo "$url"
}

fetch_logo_repo() {
    [[ "$SKIP_LOGOS" == "1" || -z "$GITHUB_REPO" ]] && return 0
    local clone_url; clone_url="$(build_clone_url "$GITHUB_REPO" "$GITHUB_TOKEN")"

    if [[ -d "$LOGO_CLONE_DIR/.git" ]]; then
        log "Updating existing logo repo checkout..."
        run_cmd "$SUMMARY_LOG" sudo -u admin git -C "$LOGO_CLONE_DIR" fetch --depth 1 origin "$GITHUB_BRANCH" \
            && run_cmd "$SUMMARY_LOG" sudo -u admin git -C "$LOGO_CLONE_DIR" checkout "$GITHUB_BRANCH" \
            && run_cmd "$SUMMARY_LOG" sudo -u admin git -C "$LOGO_CLONE_DIR" reset --hard "origin/$GITHUB_BRANCH" \
            && log_ok "Logo repo updated" \
            || { log_warn "Logo repo update failed — retrying with a fresh clone"; rm -rf "$LOGO_CLONE_DIR"; }
    fi

    if [[ ! -d "$LOGO_CLONE_DIR/.git" ]]; then
        log "Cloning logo repo (branch: $GITHUB_BRANCH)..."
        rm -rf "$LOGO_CLONE_DIR"
        if sudo -u admin git clone --depth 1 -b "$GITHUB_BRANCH" "$clone_url" "$LOGO_CLONE_DIR" >>"$SUMMARY_LOG" 2>&1; then
            log_ok "Logo repo cloned to $LOGO_CLONE_DIR"
        else
            log_err "Failed to clone logo repo — check repo name/branch/token. Skipping custom logos."
            SKIP_LOGOS=1
            return 0
        fi
    fi

    if [[ ! -d "$LOGO_CLONE_DIR/$IMAGES_REPO_SUBDIR" ]]; then
        log_err "Images path not found in repo: $IMAGES_REPO_SUBDIR — skipping custom logos."
        SKIP_LOGOS=1
    fi
}

# Discovers Jupyter kernels actually present on this system. Prefers
# `jupyter kernelspec list` (authoritative — reads the same dirs Jupyter
# itself uses) run from whichever conda env has a jupyter binary, and falls
# back to scanning $KERNELS_BASE_DIR directly if that isn't available.
discover_kernels() {
    local -a found=()
    local jupyter_bin=""

    for cand in "$ENVS_DIR"/*/bin/jupyter; do
        [[ -x "$cand" ]] && { jupyter_bin="$cand"; break; }
    done

    if [[ -n "$jupyter_bin" ]]; then
        log "Discovering kernels via: $jupyter_bin kernelspec list"
        while IFS= read -r kname; do
            [[ -n "$kname" ]] && found+=("$kname")
        done < <(sudo -u admin "$jupyter_bin" kernelspec list 2>/dev/null | tail -n +2 | awk '{print $1}')
    fi

    if [[ ${#found[@]} -eq 0 && -d "$KERNELS_BASE_DIR" ]]; then
        log "Falling back to directory scan: $KERNELS_BASE_DIR"
        for d in "$KERNELS_BASE_DIR"/*/; do
            [[ -f "${d}kernel.json" ]] && found+=("$(basename "$d")")
        done
    fi

    printf '%s\n' "${found[@]}"
}

# Replaces logo-32x32.png / logo-64x64.png / logo-svg.svg inside an installed
# kernel's directory (alongside its kernel.json) with the matching files
# from the cloned repo.
apply_kernel_logo() {
    local kname="$1"
    local folder="${LOGO_MAP[$kname]:-}"
    if [[ -z "$folder" ]]; then
        log_warn "No logo mapping defined for kernel: $kname — leaving default logo"
        return 0
    fi

    local src_dir="$LOGO_CLONE_DIR/$IMAGES_REPO_SUBDIR/$folder"
    local kdir="$KERNELS_BASE_DIR/$kname"

    if [[ ! -d "$src_dir" ]]; then
        log_warn "Logo folder not found for $kname: $src_dir — skipping"
        return 0
    fi
    if [[ ! -f "$kdir/kernel.json" ]]; then
        log_warn "Kernel not found at $kdir — skipping logo for $kname"
        return 0
    fi

    local copied=0
    for f in logo-32x32.png logo-64x64.png logo-svg.svg; do
        if [[ -f "$src_dir/$f" ]]; then
            cp -f "$src_dir/$f" "$kdir/$f"
            copied=1
        fi
    done

    if [[ $copied -eq 1 ]]; then
        chmod a+rX "$kdir"/logo-* 2>/dev/null || true
        log_ok "Custom logo applied: $kname (from $folder)"
    else
        log_warn "No logo-32x32.png / logo-64x64.png / logo-svg.svg found in $src_dir"
    fi
}

prompt_github_details
fetch_logo_repo

if [[ "$SKIP_LOGOS" != "1" ]]; then
    log "Checking installed applications against their Jupyter kernels..."
    mapfile -t INSTALLED_KERNELS < <(discover_kernels)

    if [[ ${#INSTALLED_KERNELS[@]} -eq 0 ]]; then
        log_warn "No installed Jupyter kernels found — nothing to re-brand"
    else
        log_ok "Found ${#INSTALLED_KERNELS[@]} installed kernel(s): ${INSTALLED_KERNELS[*]}"
        for kname in "${INSTALLED_KERNELS[@]}"; do
            if [[ -n "${LOGO_MAP[$kname]:-}" ]]; then
                apply_kernel_logo "$kname"
            else
                log_skip "Kernel '$kname' has no known logo mapping — leaving as-is"
            fi
        done
        chmod -R a+rX "$KERNELS_BASE_DIR" 2>/dev/null || true
    fi
else
    log_skip "Custom kernel logo step skipped"
fi

# =============================================================================
# PHASE 3 — Permissions & summary
# =============================================================================
section "PHASE 3: Final Permissions & Summary"

chown -R admin:admin "$CONDA_DIR"
chmod -R 755 "$CONDA_DIR"
chmod -R a+rX "$MODULEFILES_DIR"
log_ok "Permissions applied"

if systemctl is-active --quiet jupyterhub 2>/dev/null; then
    systemctl restart jupyterhub && log_ok "JupyterHub restarted — kernels now live"
else
    log_warn "JupyterHub not running — start it to use kernels"
fi

echo ""
echo -e "${C}════════════════════════════════════════════════════════════════${NC}"
echo -e "${C}  QUANTUM STACK — INSTALLATION SUMMARY${NC}"
echo -e "${C}════════════════════════════════════════════════════════════════${NC}"
printf "  ${W}%-28s %-22s %s${NC}\n" "Framework" "Env" "Version"
echo "  ──────────────────────────────────────────────────────────────"
for row in \
    "PennyLane:pennylane_env:import pennylane; print(pennylane.__version__)" \
    "Qiskit:qiskit_env:import qiskit; print(qiskit.__version__)" \
    "QCircuits:qcircuits_env:import qcircuits; print(qcircuits.__version__)" \
    "QuEST:quest_env:import pyquest; print(pyquest.__version__)" \
    "TF Quantum:tensorflowQ_env:import tensorflow_quantum as t; print(t.__version__)" \
    "Perceval:perceval_env:import perceval; print(perceval.__version__)" \
    "Munich QT:MunichQuantumT_env:import mqt.ddsim as m; print(m.__version__)" \
    "liboqs:oqs_env:print('built-from-source')" \
    "Bloch Sphere:bloch_env:import qutip; print(qutip.__version__)" \
    "Cirq:cirq_env:import cirq; print(cirq.__version__)" \
    "Qulacs:qulacs_env:import qulacs; print(qulacs.__version__)" \
    "Strawberry Fields:strawberryfd_env:import strawberryfields as s; print(s.__version__)" \
    "QuTiP+QIP:qutip_env:import qutip; print(qutip.__version__)" \
    "OpenFermion+PySCF:openfermion_env:import openfermion; print(openfermion.__version__)" \
    "Mitiq:mitiq_env:import mitiq; print(mitiq.__version__)" \
    "NVIDIA CUDA-Q:cudaq_env:import cudaq; print(cudaq.__version__)"; do
    IFS=':' read -r NAME ENV_N SNIPPET <<< "$row"
    VER=$("$ENVS_DIR/$ENV_N/bin/python" -c "$SNIPPET" 2>/dev/null || echo "—")
    if [[ "$VER" == "—" ]]; then
        printf "  ${R}%-28s %-22s %s${NC}\n" "$NAME" "$ENV_N" "$VER"
    else
        printf "  ${G}%-28s${NC} ${D}%-22s${NC} ${W}%s${NC}\n" "$NAME" "$ENV_N" "$VER"
    fi
done
echo -e "${C}════════════════════════════════════════════════════════════════${NC}"
echo ""
echo "  Logs    : $LOG_DIR"
echo "  Envs    : $ENVS_DIR"
echo "  Modules : $MODULEFILES_DIR"
echo "  Kernels : /usr/local/share/jupyter/kernels/"
echo ""
echo "  Load a module:   source /etc/profile.d/modules.sh && module load pennylane"
echo "  List modules:    module avail"
echo ""

