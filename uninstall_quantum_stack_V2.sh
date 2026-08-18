#!/bin/bash
# =============================================================================
# Quantum Stack — Complete Uninstall Script (RHEL Linux)
# Removes everything installed by install_quantum_stack.sh:
#   - All 17 conda environments
#   - All JupyterHub kernels
#   - All Lmod module files
#   - Miniconda itself
#   - Custom module path profile script
#   - All logs
#   - Temp/build files (/tmp)
#   - Lmod (dnf package)
#
# SAFE: confirms before wiping. Each step skipped if already gone.
#
# Usage:
#   sudo bash uninstall_quantum_stack.sh
# =============================================================================

set -eo pipefail

# ── Paths (must match install script) ────────────────────────────────────────
CONDA_DIR="/home/apps/miniconda"
ENVS_DIR="$CONDA_DIR/envs"
MODULEFILES_DIR="/home/apps/modulefiles"
LOG_DIR="/home/apps/logs"
MINICONDA_INSTALLER="/tmp/Miniconda3-latest-Linux-x86_64.sh"
LIBOQS_SRC="/tmp/liboqs"
KERNEL_PREFIX="/usr/local/share/jupyter/kernels"
CUSTOM_MOD_SCRIPT="/etc/profile.d/custom_modules.sh"

# ── All conda environment names ───────────────────────────────────────────────
ALL_ENVS=(
    pennylane_env
    qiskit_env
    qcircuits_env
    quest_env
    tensorflowQ_env
    perceval_env
    MunichQuantumT_env
    oqs_env
    bloch_env
    cirq_env
    qulacs_env
    strawberryfd_env
    qutip_env
    openfermion_env
    mitiq_env
    xacc_env
    cudaq_env
)

# ── All JupyterHub kernel names ───────────────────────────────────────────────
ALL_KERNELS=(
    pennylane
    qiskit
    qcircuits
    quest
    tensorflowQ
    perceval
    mqt
    oqs
    bloch
    cirq
    qulacs
    strawberryfields
    qutip
    openfermion
    mitiq
    xacc
    cudaq
)

# ── All Lmod module subdirectories ────────────────────────────────────────────
ALL_MODULES=(
    pennylane
    qiskit
    qcircuits
    quest
    tensorflowQ
    perceval
    mqt
    oqs
    bloch
    cirq
    qulacs
    strawberryfields
    qutip
    openfermion
    mitiq
    xacc
    cudaq
)

# ── Colors & logging ──────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

log()      { echo -e "[$(date '+%H:%M:%S')] $*"; }
log_ok()   { echo -e "  ${GREEN}✔${NC}  $*"; }
log_skip() { echo -e "  ${YELLOW}⊘${NC}  $*"; }
log_warn() { echo -e "  ${YELLOW}⚠${NC}  $*"; }
section()  { echo -e "\n${CYAN}════════════════════════════════════════${NC}"
             echo -e "${CYAN}  $*${NC}"
             echo -e "${CYAN}════════════════════════════════════════${NC}"; }

# ── Root check ────────────────────────────────────────────────────────────────
[[ $EUID -ne 0 ]] && { echo "Run as root: sudo bash $0"; exit 1; }

# ── Confirmation prompt ───────────────────────────────────────────────────────
echo ""
echo -e "${RED}${BOLD}================================================================${NC}"
echo -e "${RED}${BOLD}  QUANTUM STACK — FULL UNINSTALL                                ${NC}"
echo -e "${RED}${BOLD}  This will permanently remove:                                 ${NC}"
echo -e "${RED}${BOLD}    • All 17 conda environments under $ENVS_DIR   ${NC}"
echo -e "${RED}${BOLD}    • Miniconda at $CONDA_DIR                     ${NC}"
echo -e "${RED}${BOLD}    • All JupyterHub quantum kernels               ${NC}"
echo -e "${RED}${BOLD}    • All Lmod module files under $MODULEFILES_DIR ${NC}"
echo -e "${RED}${BOLD}    • Install logs at $LOG_DIR                     ${NC}"
echo -e "${RED}${BOLD}    • Temp build files in /tmp                     ${NC}"
echo -e "${RED}${BOLD}    • Lmod (dnf package)                           ${NC}"
echo -e "${RED}${BOLD}================================================================${NC}"
echo ""
echo -e "  ${YELLOW}JupyterHub itself will NOT be removed by this script.${NC}"
echo -e "  ${YELLOW}Node.js, Python3 (dnf packages) will NOT be removed.${NC}"
echo ""
read -rp "  Type YES to confirm full uninstall: " CONFIRM
[[ "$CONFIRM" == "YES" ]] || { echo "Aborted — nothing removed."; exit 0; }
echo ""

# =============================================================================
# STEP 1 — Remove all conda environments
# =============================================================================
section "STEP 1: Remove Conda Environments"

for ENV in "${ALL_ENVS[@]}"; do
    ENV_PATH="$ENVS_DIR/$ENV"
    if [[ -d "$ENV_PATH" ]]; then
        log "Removing env: $ENV..."
        rm -rf "$ENV_PATH"
        log_ok "Removed: $ENV_PATH"
    else
        log_skip "Env not found: $ENV"
    fi
done

# =============================================================================
# STEP 2 — Remove Miniconda entirely
# =============================================================================
section "STEP 2: Remove Miniconda"

if [[ -d "$CONDA_DIR" ]]; then
    log "Removing Miniconda at $CONDA_DIR..."
    rm -rf "$CONDA_DIR"
    log_ok "Removed: $CONDA_DIR"
else
    log_skip "Miniconda not found at $CONDA_DIR"
fi

if [[ -f "$MINICONDA_INSTALLER" ]]; then
    rm -f "$MINICONDA_INSTALLER"
    log_ok "Removed installer: $MINICONDA_INSTALLER"
else
    log_skip "Installer not found: $MINICONDA_INSTALLER"
fi

# Clean up conda init blocks from shell rc files
for RC_FILE in /root/.bashrc /root/.bash_profile /home/*/.bashrc /home/*/.bash_profile; do
    [[ -f "$RC_FILE" ]] || continue
    if grep -q "conda initialize" "$RC_FILE" 2>/dev/null; then
        sed -i '/# >>> conda initialize >>>/,/# <<< conda initialize <<</d' "$RC_FILE"
        log_ok "Cleaned conda init block from $RC_FILE"
    fi
done

# =============================================================================
# STEP 3 — Remove JupyterHub kernels
# =============================================================================
section "STEP 3: Remove JupyterHub Kernels"

for KERNEL in "${ALL_KERNELS[@]}"; do
    KERNEL_PATH="$KERNEL_PREFIX/$KERNEL"
    if [[ -d "$KERNEL_PATH" ]]; then
        rm -rf "$KERNEL_PATH"
        log_ok "Removed kernel: $KERNEL"
    else
        log_skip "Kernel not found: $KERNEL"
    fi
done

# =============================================================================
# STEP 4 — Remove Lmod module files
# =============================================================================
section "STEP 4: Remove Lmod Module Files"

for MOD in "${ALL_MODULES[@]}"; do
    MOD_PATH="$MODULEFILES_DIR/$MOD"
    if [[ -d "$MOD_PATH" ]]; then
        rm -rf "$MOD_PATH"
        log_ok "Removed module dir: $MOD_PATH"
    else
        log_skip "Module dir not found: $MOD_PATH"
    fi
done

# Remove modulefiles base dir only if now empty
if [[ -d "$MODULEFILES_DIR" ]] && [[ -z "$(ls -A "$MODULEFILES_DIR" 2>/dev/null)" ]]; then
    rm -rf "$MODULEFILES_DIR"
    log_ok "Removed empty modulefiles dir: $MODULEFILES_DIR"
fi

# =============================================================================
# STEP 5 — Remove custom module path profile script
# =============================================================================
section "STEP 5: Remove Profile Scripts"

if [[ -f "$CUSTOM_MOD_SCRIPT" ]]; then
    rm -f "$CUSTOM_MOD_SCRIPT"
    log_ok "Removed: $CUSTOM_MOD_SCRIPT"
else
    log_skip "Not found: $CUSTOM_MOD_SCRIPT"
fi

# =============================================================================
# STEP 6 — Remove temp/build files
# =============================================================================
section "STEP 6: Remove Temp & Build Files"

if [[ -d "$LIBOQS_SRC" ]]; then
    rm -rf "$LIBOQS_SRC"
    log_ok "Removed liboqs source: $LIBOQS_SRC"
else
    log_skip "liboqs source not found: $LIBOQS_SRC"
fi

# Any other quantum-related tmp dirs
for TMP_ITEM in /tmp/jupyterhub* /tmp/quest* /tmp/oqs*; do
    [[ -e "$TMP_ITEM" ]] || continue
    rm -rf "$TMP_ITEM"
    log_ok "Removed temp item: $TMP_ITEM"
done

# =============================================================================
# STEP 7 — Remove logs
# =============================================================================
section "STEP 7: Remove Install Logs"

read -rp "  Remove install logs at $LOG_DIR ? [y/N]: " DEL_LOGS
if [[ "$DEL_LOGS" =~ ^[Yy]$ ]]; then
    if [[ -d "$LOG_DIR" ]]; then
        rm -rf "$LOG_DIR"
        log_ok "Removed: $LOG_DIR"
    else
        log_skip "Log dir not found: $LOG_DIR"
    fi
else
    log_skip "Logs kept at $LOG_DIR"
fi

# =============================================================================
# STEP 8 — Restart JupyterHub to drop unregistered kernels (if running)
# =============================================================================
section "STEP 8: Refresh JupyterHub"

if systemctl is-active --quiet jupyterhub 2>/dev/null; then
    systemctl restart jupyterhub \
        && log_ok "JupyterHub restarted — removed kernels no longer appear" \
        || log_warn "JupyterHub restart failed — restart manually: systemctl restart jupyterhub"
else
    log_skip "JupyterHub not running — no restart needed"
fi

# =============================================================================
# STEP 9 — Remove Lmod (dnf package)
# =============================================================================
section "STEP 9: Remove Lmod"

read -rp "  Remove Lmod system package via dnf? [y/N]: " DEL_LMOD
if [[ "$DEL_LMOD" =~ ^[Yy]$ ]]; then
    if rpm -q Lmod &>/dev/null; then
        log "Removing Lmod via dnf..."
        dnf remove -y Lmod \
            && log_ok "Lmod removed successfully" \
            || log_warn "dnf remove Lmod failed — remove manually: dnf remove Lmod"
    else
        log_skip "Lmod is not installed (rpm -q Lmod found nothing)"
    fi
else
    log_skip "Lmod kept — remove manually if needed: dnf remove Lmod"
fi

# =============================================================================
# Summary
# =============================================================================
echo ""
echo -e "${GREEN}════════════════════════════════════════${NC}"
echo -e "${GREEN}  UNINSTALL COMPLETE${NC}"
echo -e "${GREEN}════════════════════════════════════════${NC}"
echo ""
echo "  Removed:"
echo "    • 17 conda environments  ($ENVS_DIR)"
echo "    • Miniconda              ($CONDA_DIR)"
echo "    • JupyterHub kernels     ($KERNEL_PREFIX/pennylane .. cudaq)"
echo "    • Lmod module files      ($MODULEFILES_DIR)"
echo "    • Profile script         ($CUSTOM_MOD_SCRIPT)"
echo "    • Temp/build files       (/tmp/liboqs, /tmp/jupyterhub*, ...)"
echo "    • Lmod (dnf package)     (if confirmed in Step 9)"
echo ""
echo "  NOT removed (system packages — remove manually if needed):"
echo "    • Node.js    →  dnf remove nodejs npm"
echo "    • Python3    →  dnf remove python3"
echo "    • git/cmake  →  dnf remove git cmake make gcc gcc-c++"
echo ""
