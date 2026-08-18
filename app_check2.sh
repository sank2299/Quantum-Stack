#!/bin/bash
# =============================================================================
# Quantum Stack Validation & Health-Check Script v2
# Uses Multi-Tiered Verification:
# 1. importlib.metadata -> Extracts version safely without executing code.
# 2. Import Smoke Test  -> Verifies the library doesn't crash on execution.
# 3. Dual-Path Check    -> Checks both lib64/ and lib/ for compiled C objects.
# =============================================================================

ENVS_DIR="/home/apps/miniconda/envs"

# ── Colors ────────────────────────────────────────────────────────────────────
R='\033[0;31m'; G='\033[0;32m'; Y='\033[1;33m'
C='\033[0;36m'; W='\033[1;37m'; D='\033[2m'; NC='\033[0m'

# Formatted Status Badges (14 visual characters each for perfect table alignment)
STAT_ON="[${G}ONLINE${NC}]      " 
STAT_CR="[${Y}IMPORT CRASH${NC}]" 
STAT_MI="[${R}MISSING${NC}]     " 
STAT_FL="[${R}FAIL${NC}]        " 

echo -e "${C}════════════════════════════════════════════════════════════════${NC}"
echo -e "${C}  QUANTUM STACK DISCOVERY & HEALTH AUDIT (V2)${NC}"
echo -e "${C}════════════════════════════════════════════════════════════════${NC}"
printf "  %-25s %-22s %-14s %s\n" "Framework" "Conda Environment" "Status" "Version / Notes"
echo "  ────────────────────────────────────────────────────────────────"

PASSED=0
TOTAL=0

# Matrix Format: "Display Name : Env Name : Check Type : Target Import/Path : Pip Package Name"
STACK_MATRIX=(
    "PennyLane:pennylane_env:python:pennylane:pennylane"
    "Qiskit:qiskit_env:python:qiskit:qiskit"
    "QCircuits:qcircuits_env:python:qcircuits:QCircuits"
    "QuEST:quest_env:python:pyquest:pyquest"
    "TF Quantum:tensorflowQ_env:python:tensorflow_quantum:tensorflow-quantum"
    "Perceval:perceval_env:python:perceval:perceval-quandela"
    "Munich QT:MunichQuantumT_env:python:mqt.ddsim:mqt.ddsim"
    "liboqs:oqs_env:file:lib64/liboqs.so,lib/liboqs.so:none"
    "Bloch Sphere:bloch_env:python:qutip:qutip"
    "Cirq:cirq_env:python:cirq:cirq"
    "Qulacs:qulacs_env:python:qulacs:qulacs"
    "Strawberry Fields:strawberryfd_env:python:strawberryfields:strawberryfields"
    "QuTiP + QIP:qutip_env:python:qutip_qip:qutip-qip"
    "OpenFermion + PySCF:openfermion_env:python:openfermion:openfermion"
    "Mitiq:mitiq_env:python:mitiq:mitiq"
    "NVIDIA CUDA-Q:cudaq_env:python:cudaq:cudaq"
)

for row in "${STACK_MATRIX[@]}"; do
    ((TOTAL++))
    IFS=':' read -r NAME ENV_NAME TYPE TARGET PKG_NAME <<< "$row"
    ENV_PATH="$ENVS_DIR/$ENV_NAME"
    
    # 1. Check if Environment Directory Exists
    if [[ ! -d "$ENV_PATH" ]]; then
        printf "  %-25s %-22s %b %s\n" "$NAME" "$ENV_NAME" "$STAT_MI" "Environment missing"
        continue
    fi

    # 2. Python Framework Verification
    if [[ "$TYPE" == "python" ]]; then
        PY_BIN="$ENV_PATH/bin/python"
        
        if [[ ! -x "$PY_BIN" ]]; then
            printf "  %-25s %-22s %b %s\n" "$NAME" "$ENV_NAME" "$STAT_FL" "No Python Exec"
            continue
        fi

        # Extract version via manifest (Safe)
        VER=$("$PY_BIN" -c "import importlib.metadata; print(importlib.metadata.version('$PKG_NAME'))" 2>/dev/null)
        [[ -z "$VER" ]] && VER="Unknown"
        
        # Clean up overly long strings (e.g., CUDA-Q)
        VER=$(echo "$VER" | head -n 1 | cut -d ' ' -f 1)

        # Run the functional Smoke Test
        if "$PY_BIN" -c "import $TARGET" &>/dev/null; then
            printf "  %-25s %-22s %b %s\n" "$NAME" "$ENV_NAME" "$STAT_ON" "$VER"
            ((PASSED++))
        else
            # Import failed. Evaluate if it's a dependency crash or actually missing.
            if [[ "$VER" != "Unknown" ]]; then
                printf "  %-25s %-22s %b v%s (Dependency Error)\n" "$NAME" "$ENV_NAME" "$STAT_CR" "$VER"
            else
                printf "  %-25s %-22s %b %s\n" "$NAME" "$ENV_NAME" "$STAT_MI" "Module not found"
            fi
        fi

    # 3. C/C++ Binary File Verification
    elif [[ "$TYPE" == "file" ]]; then
        FOUND=0
        IFS=',' read -ra PATHS <<< "$TARGET"
        
        # Check all possible library paths (lib64 for RHEL, lib for Debian)
        for P in "${PATHS[@]}"; do
            if [[ -f "$ENV_PATH/$P" ]]; then
                FOUND=1
                break
            fi
        done
        
        if [[ $FOUND -eq 1 ]]; then
            # Extract version from CMake headers if available
            VER=$(grep -m1 "OQS_VERSION" "$ENV_PATH/include/oqs/oqsconfig.h" 2>/dev/null | grep -oP '\d+\.\d+\.\d+' || echo "Active")
            printf "  %-25s %-22s %b %s\n" "$NAME" "$ENV_NAME" "$STAT_ON" "$VER"
            ((PASSED++))
        else
            printf "  %-25s %-22s %b %s\n" "$NAME" "$ENV_NAME" "$STAT_FL" "Shared object missing"
        fi
    fi
done

echo "  ────────────────────────────────────────────────────────────────"
# Print final score/metric
if [[ $PASSED -eq $TOTAL ]]; then
    echo -e "  ${G}Audit Result: ALL PASSED ($PASSED/$TOTAL environments are fully functional).${NC}"
elif [[ $PASSED -gt 0 ]]; then
    echo -e "  ${Y}Audit Result: PARTIAL ($PASSED/$TOTAL functional. Review any crashes).${NC}"
else
    echo -e "  ${R}Audit Result: CRITICAL FAILURE (0/$TOTAL environments are responsive).${NC}"
fi
echo -e "${C}════════════════════════════════════════════════════════════════${NC}"
echo ""
