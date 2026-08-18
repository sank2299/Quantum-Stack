#!/bin/bash
# =============================================================================
# JupyterHub 4.0.1 — Install & Configure
#
# IDEMPOTENT — safe to re-run:
#   - Node.js / configurable-http-proxy : skipped if already installed
#   - JupyterHub pip install            : skipped if already installed
#   - Config file                       : skipped if already exists
#   - Systemd service                   : skipped if already exists
#
# Usage:
#   sudo bash install_jupyterhub.sh
# =============================================================================

set -euo pipefail

# ── Variables ─────────────────────────────────────────────────────────────────
JUPYTERHUB_VERSION="4.0.1"
JUPYTERHUB_DIR="/home/apps/jupyterhub"
CONFIG_FILE="$JUPYTERHUB_DIR/jupyterhub_config.py"
SERVICE_FILE="/etc/systemd/system/jupyterhub.service"

JUPYTERHUB_URL="https://github.com/jupyterhub/jupyterhub/archive/refs/tags/${JUPYTERHUB_VERSION}.tar.gz"
JUPYTERHUB_TARBALL="/tmp/jupyterhub-${JUPYTERHUB_VERSION}.tar.gz"

# ── Extraction destination under /home/apps ───────────────────────────────────
JUPYTERHUB_EXT_DIR="/home/apps/jupyterhub-${JUPYTERHUB_VERSION}/Jupyter_ext"
JUPYTERHUB_SRC="$JUPYTERHUB_EXT_DIR/jupyterhub-${JUPYTERHUB_VERSION}"

LOG_DIR="/var/log/jupyterhub"
INSTALL_LOG="$LOG_DIR/jupyterhub_install.log"

# ── Logging helpers ───────────────────────────────────────────────────────────
mkdir -p "$LOG_DIR"

log()      { echo "[$(date '+%H:%M:%S')] $*" | tee -a "$INSTALL_LOG"; }
log_ok()   { echo "  ✔  $*" | tee -a "$INSTALL_LOG"; }
log_skip() { echo "  ⊘  $*" | tee -a "$INSTALL_LOG"; }
log_err()  { echo "  ✘  $*" | tee -a "$INSTALL_LOG"; exit 1; }

log "=== JupyterHub ${JUPYTERHUB_VERSION} Installer — $(date) ==="

# ── Root check ────────────────────────────────────────────────────────────────
[[ $EUID -ne 0 ]] && log_err "Run this script as root: sudo bash $0"

# =============================================================================
# STEP 1 — Node.js & configurable-http-proxy
# =============================================================================
log "=== STEP 1: Node.js & configurable-http-proxy ==="

if command -v node &>/dev/null; then
    log_skip "Node.js already installed ($(node --version))"
else
    log "Installing Node.js and npm via dnf..."
    dnf install -y nodejs npm >> "$INSTALL_LOG" 2>&1 \
        && log_ok "Node.js $(node --version) installed" \
        || log_err "Node.js install failed — see $INSTALL_LOG"
fi

if command -v configurable-http-proxy &>/dev/null; then
    log_skip "configurable-http-proxy already installed"
else
    log "Installing configurable-http-proxy..."
    npm install -g configurable-http-proxy@4.6.3 >> "$INSTALL_LOG" 2>&1 \
        && log_ok "configurable-http-proxy installed" \
        || log_err "configurable-http-proxy install failed — see $INSTALL_LOG"
fi

# =============================================================================
# STEP 2 — Install JupyterHub from source (system Python3)
# =============================================================================
log "=== STEP 2: JupyterHub install (v${JUPYTERHUB_VERSION}) ==="

if python3 -c "import jupyterhub" &>/dev/null; then
    log_skip "JupyterHub already installed ($(python3 -c 'import jupyterhub; print(jupyterhub.__version__)'))"
else
    # Download tarball
    if [[ -f "$JUPYTERHUB_TARBALL" ]]; then
        log_skip "Tarball already at $JUPYTERHUB_TARBALL"
    else
        log "Downloading JupyterHub ${JUPYTERHUB_VERSION} from GitHub..."
        wget -q "$JUPYTERHUB_URL" -O "$JUPYTERHUB_TARBALL" >> "$INSTALL_LOG" 2>&1 \
            && log_ok "Tarball downloaded to $JUPYTERHUB_TARBALL" \
            || log_err "Download failed — see $INSTALL_LOG"
    fi

    # ── MODIFIED: Extract into /home/apps/jupyterhub-<version>/Jupyter_ext ──
    log "Creating extraction directory at $JUPYTERHUB_EXT_DIR..."
    mkdir -p "$JUPYTERHUB_EXT_DIR"

    log "Extracting source to $JUPYTERHUB_EXT_DIR..."
    tar -xzf "$JUPYTERHUB_TARBALL" -C "$JUPYTERHUB_EXT_DIR" >> "$INSTALL_LOG" 2>&1 \
        && log_ok "Source extracted to $JUPYTERHUB_SRC" \
        || log_err "Extraction failed — see $INSTALL_LOG"

    # Install from source + jupyterlab
    log "Installing JupyterHub from source via pip..."
    pip3 install "$JUPYTERHUB_SRC" jupyterlab >> "$INSTALL_LOG" 2>&1 \
        && log_ok "JupyterHub ${JUPYTERHUB_VERSION} + JupyterLab installed" \
        || log_err "JupyterHub install failed — see $INSTALL_LOG"

    # Source tree is kept at $JUPYTERHUB_EXT_DIR (not cleaned up) per new layout
    log_ok "Source tree retained at $JUPYTERHUB_EXT_DIR"
fi

# =============================================================================
# STEP 3 — SELinux context for binaries
# =============================================================================
log "=== STEP 3: SELinux context ==="

if command -v chcon &>/dev/null; then
    JHUB_BIN_DIR="$(dirname "$(which jupyterhub)")"
    chcon -R -t bin_t "$JHUB_BIN_DIR/" >> "$INSTALL_LOG" 2>&1 \
        && log_ok "SELinux bin_t context applied to $JHUB_BIN_DIR/" \
        || log "  ⚠  chcon failed — SELinux may block execution (non-fatal, continuing)"
else
    log_skip "chcon not available — skipping SELinux context step"
fi

# =============================================================================
# STEP 4 — JupyterHub directory & config
# =============================================================================
log "=== STEP 4: JupyterHub config ==="

mkdir -p "$JUPYTERHUB_DIR"

if [[ -f "$CONFIG_FILE" ]]; then
    log_skip "Config already exists at $CONFIG_FILE"
else
    log "Generating default jupyterhub_config.py..."
    cd "$JUPYTERHUB_DIR"
    jupyterhub --generate-config >> "$INSTALL_LOG" 2>&1 \
        && log_ok "Default config generated" \
        || log_err "Config generation failed — see $INSTALL_LOG"

    log "Applying settings..."
    cat >> "$CONFIG_FILE" << 'PYEOF'

# ── JupyterHub settings ───────────────────────────────────────────────────────
c = get_config()  # noqa

# Bind on localhost only
c.JupyterHub.bind_url = 'http://127.0.0.1:8000'

# Allow all system (PAM) users to log in
c.Authenticator.allow_all = True

# Default UI: JupyterLab
#c.Spawner.default_url = '/lab'

# Cookie secret and DB in the hub directory
#c.JupyterHub.cookie_secret_file = '/home/apps/jupyterhub/jupyterhub_cookie_secret'
#c.JupyterHub.db_url             = 'sqlite:////home/apps/jupyterhub/jupyterhub.sqlite'
PYEOF
    log_ok "Config written to $CONFIG_FILE"
fi

# =============================================================================
# STEP 5 — systemd service
# =============================================================================
log "=== STEP 5: systemd service ==="

if [[ -f "$SERVICE_FILE" ]]; then
    log_skip "Service file already exists at $SERVICE_FILE"
else
    JHUB_BIN="$(which jupyterhub)"
    log "Creating systemd service at $SERVICE_FILE..."
    cat > "$SERVICE_FILE" << EOF
[Unit]
Description=JupyterHub ${JUPYTERHUB_VERSION}
After=network.target

[Service]
User=root
Restart=always
#Environment=PATH=/usr/local/bin:/usr/bin:/bin
ExecStart=${JHUB_BIN} -f ${CONFIG_FILE}
WorkingDirectory=${JUPYTERHUB_DIR}
#StandardOutput=append:${LOG_DIR}/jupyterhub.log
#StandardError=append:${LOG_DIR}/jupyterhub-error.log

[Install]
WantedBy=multi-user.target
EOF
    log_ok "Service file created"

    log "Enabling and starting jupyterhub service..."
    systemctl daemon-reload              >> "$INSTALL_LOG" 2>&1
    systemctl enable jupyterhub          >> "$INSTALL_LOG" 2>&1 && log_ok "Service enabled (auto-start on boot)"
    systemctl start  jupyterhub          >> "$INSTALL_LOG" 2>&1 && log_ok "Service started"
fi

# =============================================================================
# STEP 6 — C-DAC India Theme installation
# =============================================================================
log "=== STEP 6: JupyterHub / JupyterLab theme ==="

LABEXT_DIR="$JUPYTERHUB_DIR/jupyter_ext/labextensions"
CDAC_EXT_DIR="$LABEXT_DIR/@cdac"
THEME_ZIP="$CDAC_EXT_DIR/jupyterlab-theme.zip"
THEME_URL="https://drive.google.com/uc?export=download&id=18ru_PE_OZC4i5a4MZGM-j6s0pcv3GOzn"

# Require unzip
if ! command -v unzip &>/dev/null; then
    log "Installing unzip..."
    dnf install -y unzip >> "$INSTALL_LOG" 2>&1 \
        && log_ok "unzip installed" \
        || log_err "unzip install failed — see $INSTALL_LOG"
fi

# Create @cdac labextensions directory
log "Creating labextensions directory at $CDAC_EXT_DIR..."
mkdir -p "$CDAC_EXT_DIR"

# Download theme zip (always refresh to pick up upstream updates)
log "Downloading C-DAC India Theme from Google Drive..."
wget --no-check-certificate \
     "$THEME_URL" \
     -O "$THEME_ZIP" >> "$INSTALL_LOG" 2>&1 \
    && log_ok "Theme zip downloaded to $THEME_ZIP" \
    || log_err "Theme download failed — see $INSTALL_LOG"

# Extract and clean up zip
log "Extracting theme..."
unzip -o "$THEME_ZIP" -d "$CDAC_EXT_DIR" >> "$INSTALL_LOG" 2>&1 \
    && log_ok "Theme extracted to $CDAC_EXT_DIR" \
    || log_err "Theme extraction failed — see $INSTALL_LOG"

rm -f "$THEME_ZIP"
log_ok "Removed theme zip archive"

# Write overrides.json to activate the theme
JUPYTER_DATA_DIR="$(jupyter --data-dir)"
SETTINGS_DIR="$JUPYTER_DATA_DIR/lab/settings"

log "Writing theme override to $SETTINGS_DIR/overrides.json..."
mkdir -p "$SETTINGS_DIR"
cat > "$SETTINGS_DIR/overrides.json" << 'EOF'
{
  "@jupyterlab/apputils-extension:themes": {
    "theme": "C-DAC India Theme"
  }
}
EOF
log_ok "overrides.json written — C-DAC India Theme activated"

# Verify extension is listed
log "Verifying installed lab extensions..."
jupyter labextension list >> "$INSTALL_LOG" 2>&1 \
    && log_ok "Extension list written to install log" \
    || log "  ⚠  Could not list extensions (non-fatal)"

log_ok "Theme installation complete"

# ── Final status ──────────────────────────────────────────────────────────────
sleep 2
log "=== Installation Summary ==="
if systemctl is-active --quiet jupyterhub; then
    log_ok "JupyterHub is RUNNING at http://127.0.0.1:8000"
else
    log "  ⚠  Service not active — check: journalctl -u jupyterhub -n 50"
    log "                          or:    tail -50 $LOG_DIR/jupyterhub-error.log"
fi

echo ""
echo "  Install log : $INSTALL_LOG"
echo "  Config      : $CONFIG_FILE"
echo "  Service     : $SERVICE_FILE"
echo "  Theme dir   : $CDAC_EXT_DIR"
echo "  Overrides   : $SETTINGS_DIR/overrides.json"
echo ""
echo "  Commands:"
echo "    sudo systemctl status  jupyterhub"
echo "    sudo systemctl restart jupyterhub"
echo "    sudo journalctl -u jupyterhub -f"
echo ""
