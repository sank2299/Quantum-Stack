#!/bin/bash
# =============================================================================
# JupyterHub 4.0.1 — Uninstall & Cleanup
#
# This script reverses the installation process:
#   - Stops and removes the systemd service
#   - Uninstalls JupyterHub and JupyterLab via pip
#   - Uninstalls configurable-http-proxy via npm
#   - Removes C-DAC theme overrides
#   - Deletes config, source, and log directories
#
# Usage:
#   sudo bash uninstall_jupyterhub.sh
# =============================================================================

set -euo pipefail

# ── Variables ─────────────────────────────────────────────────────────────────
JUPYTERHUB_VERSION="4.0.1"
JUPYTERHUB_DIR="/home/apps/jupyterhub"
JUPYTERHUB_EXT_BASE="/home/apps/jupyterhub-${JUPYTERHUB_VERSION}"
SERVICE_FILE="/etc/systemd/system/jupyterhub.service"
JUPYTERHUB_TARBALL="/tmp/jupyterhub-${JUPYTERHUB_VERSION}.tar.gz"
LOG_DIR="/var/log/jupyterhub"
UNINSTALL_LOG="/tmp/jupyterhub_uninstall.log"

# ── Logging helpers ───────────────────────────────────────────────────────────
log()      { echo "[$(date '+%H:%M:%S')] $*" | tee -a "$UNINSTALL_LOG"; }
log_ok()   { echo "  ✔  $*" | tee -a "$UNINSTALL_LOG"; }
log_skip() { echo "  ⊘  $*" | tee -a "$UNINSTALL_LOG"; }
log_err()  { echo "  ✘  $*" | tee -a "$UNINSTALL_LOG"; exit 1; }

log "=== JupyterHub ${JUPYTERHUB_VERSION} Uninstaller — $(date) ==="

# ── Root check ────────────────────────────────────────────────────────────────
[[ $EUID -ne 0 ]] && log_err "Run this script as root: sudo bash $0"

# =============================================================================
# STEP 1 — Stop and remove systemd service
# =============================================================================
log "=== STEP 1: systemd service cleanup ==="

if systemctl is-active --quiet jupyterhub; then
    log "Stopping jupyterhub service..."
    systemctl stop jupyterhub >> "$UNINSTALL_LOG" 2>&1
    log_ok "Service stopped"
else
    log_skip "JupyterHub service is not running"
fi

if systemctl is-enabled --quiet jupyterhub 2>/dev/null; then
    log "Disabling jupyterhub service..."
    systemctl disable jupyterhub >> "$UNINSTALL_LOG" 2>&1
    log_ok "Service disabled"
fi

if [[ -f "$SERVICE_FILE" ]]; then
    log "Removing systemd service file..."
    rm -f "$SERVICE_FILE"
    systemctl daemon-reload >> "$UNINSTALL_LOG" 2>&1
    log_ok "Service file removed and daemon reloaded"
else
    log_skip "Service file not found at $SERVICE_FILE"
fi

# =============================================================================
# STEP 2 — Remove Theme & Overrides (Do this before uninstalling jupyter)
# =============================================================================
log "=== STEP 2: C-DAC Theme overrides cleanup ==="

if command -v jupyter &>/dev/null; then
    JUPYTER_DATA_DIR="$(jupyter --data-dir)"
    SETTINGS_DIR="$JUPYTER_DATA_DIR/lab/settings"
    if [[ -f "$SETTINGS_DIR/overrides.json" ]]; then
        rm -f "$SETTINGS_DIR/overrides.json"
        log_ok "Removed theme overrides from $SETTINGS_DIR"
    else
        log_skip "No overrides.json found"
    fi
else
    log_skip "Jupyter command not found, skipping overrides cleanup"
fi

# =============================================================================
# STEP 3 — Uninstall pip packages (JupyterHub & JupyterLab)
# =============================================================================
log "=== STEP 3: Pip packages ==="

log "Uninstalling JupyterHub and JupyterLab..."
pip3 uninstall -y jupyterhub jupyterlab >> "$UNINSTALL_LOG" 2>&1 \
    && log_ok "JupyterHub and JupyterLab uninstalled" \
    || log "  ⚠  Failed to uninstall pip packages or they were not installed"

# =============================================================================
# STEP 4 — Uninstall npm packages
# =============================================================================
log "=== STEP 4: npm packages ==="

if command -v configurable-http-proxy &>/dev/null; then
    log "Uninstalling configurable-http-proxy..."
    npm uninstall -g configurable-http-proxy >> "$UNINSTALL_LOG" 2>&1 \
        && log_ok "configurable-http-proxy uninstalled" \
        || log "  ⚠  Failed to uninstall configurable-http-proxy"
else
    log_skip "configurable-http-proxy is not installed"
fi

# =============================================================================
# STEP 5 — Directory and file cleanup
# =============================================================================
log "=== STEP 5: Directory cleanup ==="

# Remove base application directory (Contains configs, sqlite db, and theme files)
if [[ -d "$JUPYTERHUB_DIR" ]]; then
    rm -rf "$JUPYTERHUB_DIR"
    log_ok "Removed $JUPYTERHUB_DIR"
fi

# Remove source extraction directory
if [[ -d "$JUPYTERHUB_EXT_BASE" ]]; then
    rm -rf "$JUPYTERHUB_EXT_BASE"
    log_ok "Removed source directory $JUPYTERHUB_EXT_BASE"
fi

# Remove logs
if [[ -d "$LOG_DIR" ]]; then
    rm -rf "$LOG_DIR"
    log_ok "Removed log directory $LOG_DIR"
fi

# Remove downloaded tarball
if [[ -f "$JUPYTERHUB_TARBALL" ]]; then
    rm -f "$JUPYTERHUB_TARBALL"
    log_ok "Removed tarball $JUPYTERHUB_TARBALL"
fi

# =============================================================================
# STEP 6 — System packages (Optional)
# =============================================================================
log "=== STEP 6: System Dependencies ==="

log "Note: Node.js, npm, and unzip were installed via dnf."
log "They have been left on the system as other applications may require them."
# Uncomment the following lines if you want to aggressively remove them:
# dnf remove -y nodejs npm unzip >> "$UNINSTALL_LOG" 2>&1
# log_ok "Removed nodejs, npm, and unzip via dnf"

log "=== Uninstallation Complete ==="
echo ""
echo "  JupyterHub has been successfully uninstalled."
echo "  Uninstall log available at: $UNINSTALL_LOG"
echo ""
