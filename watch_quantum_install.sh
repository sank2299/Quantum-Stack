#!/bin/bash
# =============================================================================
# Quantum Stack — Live Installation Monitor
# Run this in a SECOND terminal while install_quantum_stack.sh is running.
#
# Usage:
#   bash watch_quantum_install.sh
#
# Requirements:  install_quantum_stack.sh must be running in another terminal.
# =============================================================================

# ── Paths (must match install script) ────────────────────────────────────────
LOG_DIR="/home/apps/logs"
SUMMARY_LOG="$LOG_DIR/quantum_stack_install.log"
ENVS_DIR="/home/apps/miniconda/envs"
KERNEL_DIR="/usr/local/share/jupyter/kernels"
MODULEFILES_DIR="/home/apps/modulefiles"

# ── All frameworks in install order ──────────────────────────────────────────
declare -A ENV_LABEL=(
    [pennylane_env]="PennyLane"
    [qiskit_env]="Qiskit"
    [qcircuits_env]="QCircuits"
    [quest_env]="QuEST"
    [tensorflowQ_env]="TF Quantum"
    [perceval_env]="Perceval"
    [MunichQuantumT_env]="Munich QT"
    [oqs_env]="liboqs"
    [bloch_env]="Bloch Sphere"
    [cirq_env]="Cirq"
    [qulacs_env]="Qulacs"
    [strawberryfd_env]="Strawberry Fields"
    [qutip_env]="QuTiP + QIP"
    [openfermion_env]="OpenFermion"
    [mitiq_env]="Mitiq"
    [xacc_env]="XACC"
    [cudaq_env]="NVIDIA CUDA-Q"
)

ENV_ORDER=(
    pennylane_env qiskit_env qcircuits_env quest_env tensorflowQ_env
    perceval_env MunichQuantumT_env oqs_env bloch_env cirq_env
    qulacs_env strawberryfd_env qutip_env openfermion_env
    mitiq_env xacc_env cudaq_env
)

KERNEL_MAP=(
    pennylane qiskit qcircuits quest tensorflowQ
    perceval mqt oqs bloch cirq
    qulacs strawberryfields qutip openfermion
    mitiq xacc cudaq
)

MODULE_MAP=(
    pennylane qiskit qcircuits quest tensorflowQ
    perceval mqt oqs bloch cirq
    qulacs strawberryfields qutip openfermion
    mitiq xacc cudaq
)

# ── Colors ────────────────────────────────────────────────────────────────────
R='\033[0;31m'   # red
G='\033[0;32m'   # green
Y='\033[1;33m'   # yellow
C='\033[0;36m'   # cyan
B='\033[1;34m'   # blue
M='\033[0;35m'   # magenta
W='\033[1;37m'   # white bold
D='\033[2m'      # dim
NC='\033[0m'

# ── Icons ─────────────────────────────────────────────────────────────────────
ICON_DONE="✔"
ICON_FAIL="✘"
ICON_RUN="⟳"
ICON_WAIT="·"
ICON_SKIP="⊘"

# ── Terminal size ─────────────────────────────────────────────────────────────
get_term_size() {
    TERM_ROWS=$(tput lines 2>/dev/null || echo 40)
    TERM_COLS=$(tput cols  2>/dev/null || echo 120)
}

# ── Spinner ───────────────────────────────────────────────────────────────────
SPINNER_FRAMES=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
SPIN_IDX=0
spinner_next() {
    SPIN_IDX=$(( (SPIN_IDX + 1) % ${#SPINNER_FRAMES[@]} ))
    echo -n "${SPINNER_FRAMES[$SPIN_IDX]}"
}

# ── Status of a single env ────────────────────────────────────────────────────
env_status() {
    local env="$1"
    local log="$LOG_DIR/${env}.log"
    local env_path="$ENVS_DIR/$env"

    # Env dir exists → at minimum created
    if [[ -d "$env_path" ]]; then
        # Check pip log for failures
        if grep -q "ERROR\|error\|failed\|Failed" "$log" 2>/dev/null \
           && ! grep -q "Successfully installed" "$log" 2>/dev/null; then
            echo "FAIL"
        else
            echo "DONE"
        fi
        return
    fi

    # Log exists but env dir doesn't → in progress or failed
    if [[ -f "$log" ]]; then
        if grep -q "Env creation failed\|pip install failed\|ERROR" "$log" 2>/dev/null; then
            echo "FAIL"
        else
            echo "RUN"
        fi
        return
    fi

    echo "WAIT"
}

# ── Get current active step from summary log ──────────────────────────────────
current_step() {
    if [[ ! -f "$SUMMARY_LOG" ]]; then echo "Waiting for installer to start..."; return; fi
    # Last non-empty line from summary log
    grep -v '^$' "$SUMMARY_LOG" 2>/dev/null | tail -1 | sed 's/\[.*\] //'
}

# ── Get last N lines of the active env's log ──────────────────────────────────
active_env_log() {
    local lines="$1"
    # Find the most recently modified per-env log
    local latest
    latest=$(ls -t "$LOG_DIR"/*.log 2>/dev/null | grep -v quantum_stack_install | head -1)
    if [[ -z "$latest" ]]; then
        echo "  (no per-env log yet)"
        return
    fi
    echo -e "  ${D}▶ $(basename "$latest")${NC}"
    tail -"$lines" "$latest" 2>/dev/null | while IFS= read -r line; do
        # Colour key lines
        if echo "$line" | grep -qiE "error|failed|exception"; then
            echo -e "  ${R}$line${NC}"
        elif echo "$line" | grep -qiE "successfully installed|done|✔"; then
            echo -e "  ${G}$line${NC}"
        elif echo "$line" | grep -qiE "downloading|collecting|solving"; then
            echo -e "  ${C}$line${NC}"
        else
            echo -e "  ${D}$line${NC}"
        fi
    done
}

# ── Count stats ───────────────────────────────────────────────────────────────
count_stats() {
    local done=0 fail=0 run=0 wait=0
    for env in "${ENV_ORDER[@]}"; do
        case "$(env_status "$env")" in
            DONE) ((done++)) ;;
            FAIL) ((fail++)) ;;
            RUN)  ((run++))  ;;
            WAIT) ((wait++)) ;;
        esac
    done
    echo "$done $fail $run $wait"
}

# ── Draw the full dashboard ───────────────────────────────────────────────────
draw_dashboard() {
    get_term_size
    local LOG_LINES=$(( TERM_ROWS - 17 - ${#ENV_ORDER[@]} ))
    [[ $LOG_LINES -lt 3 ]] && LOG_LINES=3

    tput clear

    # ── Header ────────────────────────────────────────────────────────────────
    local now; now=$(date '+%H:%M:%S')
    printf "${W}%-${TERM_COLS}s${NC}\n" " QUANTUM STACK INSTALLER — LIVE MONITOR   $now"
    printf "${D}%${TERM_COLS}s${NC}\n" "" | tr ' ' '─'

    # ── Stats bar ─────────────────────────────────────────────────────────────
    read -r DONE FAIL RUN WAIT <<< "$(count_stats)"
    local total=${#ENV_ORDER[@]}
    local pct=$(( DONE * 100 / total ))
    local bar_width=$(( TERM_COLS - 30 ))
    local filled=$(( DONE * bar_width / total ))
    local bar=""
    for ((i=0; i<filled; i++));   do bar+="█"; done
    for ((i=filled; i<bar_width; i++)); do bar+="░"; done

    printf " ${G}${ICON_DONE} Done: %-3s${NC}  ${R}${ICON_FAIL} Fail: %-3s${NC}  ${Y}${ICON_RUN} Running: %-3s${NC}  ${D}${ICON_WAIT} Waiting: %-3s${NC}  [%3d%%]\n" \
        "$DONE" "$FAIL" "$RUN" "$WAIT" "$pct"
    printf " ${G}%s${NC}\n" "$bar"
    printf "${D}%${TERM_COLS}s${NC}\n" "" | tr ' ' '─'

    # ── Per-env status grid ───────────────────────────────────────────────────
    printf " ${W}%-3s  %-22s %-12s %-10s %-10s${NC}\n" \
        "#" "Framework" "Env" "Status" "Kernel"

    local i=0
    for env in "${ENV_ORDER[@]}"; do
        local label="${ENV_LABEL[$env]}"
        local kernel="${KERNEL_MAP[$i]}"
        local status; status=$(env_status "$env")
        local kernel_ok="—"
        [[ -d "$KERNEL_DIR/$kernel" ]] && kernel_ok="${G}${ICON_DONE}${NC}"

        local status_str color spin=""
        case "$status" in
            DONE) color="$G"; status_str="${ICON_DONE} done  " ;;
            FAIL) color="$R"; status_str="${ICON_FAIL} FAILED" ;;
            RUN)  color="$Y"; spin="$(spinner_next) "; status_str="${spin}active" ;;
            WAIT) color="$D"; status_str="${ICON_WAIT} waiting" ;;
        esac

        printf " ${D}%-3s${NC}  ${W}%-22s${NC} ${D}%-20s${NC} ${color}%-12s${NC} %b\n" \
            "$((i+1))" "$label" "$env" "$status_str" "$kernel_ok"
        ((i++))
    done

    printf "${D}%${TERM_COLS}s${NC}\n" "" | tr ' ' '─'

    # ── Current step ──────────────────────────────────────────────────────────
    local step; step=$(current_step)
    printf " ${C}▶ Current:${NC} %s\n" "$step"
    printf "${D}%${TERM_COLS}s${NC}\n" "" | tr ' ' '─'

    # ── Live log tail ─────────────────────────────────────────────────────────
    printf " ${M}Live log output:${NC}\n"
    active_env_log "$LOG_LINES"

    # ── Footer ────────────────────────────────────────────────────────────────
    printf "${D}%${TERM_COLS}s${NC}\n" "" | tr ' ' '─'
    printf " ${D}Refresh: 2s   Logs: $LOG_DIR   Press Ctrl+C to exit${NC}\n"
}

# ── Check if install is complete ──────────────────────────────────────────────
is_complete() {
    [[ -f "$SUMMARY_LOG" ]] && \
    grep -q "QUANTUM STACK INSTALLATION SUMMARY\|Permissions set" "$SUMMARY_LOG" 2>/dev/null
}

# =============================================================================
# Main loop
# =============================================================================

# Hide cursor
tput civis
trap 'tput cnorm; tput clear; echo "Monitor exited."; exit 0' INT TERM EXIT

echo -e "${C}Waiting for install_quantum_stack.sh to start...${NC}"
while [[ ! -f "$SUMMARY_LOG" ]]; do
    sleep 1
    echo -n "."
done
echo ""

while true; do
    draw_dashboard
    if is_complete; then
        sleep 1
        draw_dashboard
        tput cup $((TERM_ROWS - 2)) 0
        echo -e "\n${G}${W}  ✔  Installation complete! Press Ctrl+C to exit.${NC}"
        sleep 999
    fi
    sleep 2
done
