#!/bin/bash

################################################################################
# Portworx Thin Provisioning Demonstration Script
#
# This script compares the requested capacity in PVs with the actual
# Portworx cluster usage to demonstrate thin provisioning.
################################################################################

# ... after set -e ...

# Check for required commands
for cmd in bc jq kubectl; do
  if ! command -v $cmd &> /dev/null; then
    echo -e "${RED}Error: Required command '$cmd' is not installed.${NC}" >&2
    echo "Please install it and try again (sudo yum install bc)." >&2
    exit 1
  fi
done


set -e

# Force locale to use decimal points instead of commas
export LC_NUMERIC=C

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to print headers
print_header() {
    echo -e "\n${BLUE}================================================${NC}"
    echo -e "${BLUE}$1${NC}"
    echo -e "${BLUE}================================================${NC}\n"
}

# Function to print success
print_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

# Function to print error
print_error() {
    echo -e "${RED}✗ $1${NC}"
}

# Function to print info
print_info() {
    echo -e "${YELLOW}ℹ $1${NC}"
}

################################################################################
# STEP 1: Get Total Requested Capacity from Portworx PVs
################################################################################
print_header "STEP 1: Calculating Total Requested Capacity (Portworx PVs)"

echo "Listing all Portworx Persistent Volumes (PVs)..."

# Get list of Portworx PVs with sizes
# Filter only PVs with Portworx provisioner (pxd.portworx.com or kubernetes.io/portworx-volume)
PV_DATA=$(kubectl get pv -o json 2>/dev/null | jq -r '.items[] | select(.spec.csi.driver=="pxd.portworx.com" or .spec.portworxVolume!=null) | "\(.metadata.name) \(.spec.capacity.storage)"' 2>/dev/null)

# If jq is not available or no PVs are found, try alternative method
if [ -z "$PV_DATA" ]; then
    print_info "Trying alternative method to filter Portworx PVs..."
    PV_DATA=$(kubectl get pv --no-headers 2>/dev/null | grep -E "pxd.portworx.com|portworx" | awk '{print $1, $2}')
fi

if [ -z "$PV_DATA" ]; then
    print_error "No Portworx PVs found or error executing kubectl"
    print_info "Check if there are any PVs provisioned by Portworx in the cluster"
    exit 1
fi

# Create array to store PVs with sizes in GiB for sorting
declare -a PV_ARRAY
declare -a PV_SIZE_GIB_ARRAY

# Calculate total requested (supports Gi, Mi, Ti)
TOTAL_REQUESTED_GI=0
INDEX=0

while IFS= read -r line; do
    PV_NAME=$(echo "$line" | awk '{print $1}')
    SIZE=$(echo "$line" | awk '{print $2}')

    # Extract numeric value and unit
    VALUE=$(echo "$SIZE" | sed 's/[^0-9.]//g')
    UNIT=$(echo "$SIZE" | sed 's/[0-9.]//g')

    # Convert to GiB
    case "$UNIT" in
        Ti)
            VALUE_IN_GI=$(echo "$VALUE * 1024" | bc)
            ;;
        Gi)
            VALUE_IN_GI=$VALUE
            ;;
        Mi)
            VALUE_IN_GI=$(echo "$VALUE / 1024" | bc -l)
            ;;
        *)
            VALUE_IN_GI=$VALUE
            ;;
    esac

    # Store in arrays
    PV_ARRAY[$INDEX]="$PV_NAME|$SIZE"
    PV_SIZE_GIB_ARRAY[$INDEX]=$VALUE_IN_GI
    INDEX=$((INDEX + 1))

    TOTAL_REQUESTED_GI=$(echo "$TOTAL_REQUESTED_GI + $VALUE_IN_GI" | bc)
done <<< "$PV_DATA"

# Sort PVs by size (descending) using bubble sort
for ((i = 0; i < ${#PV_SIZE_GIB_ARRAY[@]}; i++)); do
    for ((j = i + 1; j < ${#PV_SIZE_GIB_ARRAY[@]}; j++)); do
        if (( $(echo "${PV_SIZE_GIB_ARRAY[$i]} < ${PV_SIZE_GIB_ARRAY[$j]}" | bc -l) )); then
            # Swap positions
            temp_pv="${PV_ARRAY[$i]}"
            temp_size="${PV_SIZE_GIB_ARRAY[$i]}"
            PV_ARRAY[$i]="${PV_ARRAY[$j]}"
            PV_SIZE_GIB_ARRAY[$i]="${PV_SIZE_GIB_ARRAY[$j]}"
            PV_ARRAY[$j]="$temp_pv"
            PV_SIZE_GIB_ARRAY[$j]="$temp_size"
        fi
    done
done

# Display sorted PV table
echo -e "\n╔════════════════════════════════════════════════════════════════════════════╗"
echo -e "║                    ${BLUE}PORTWORX PVs (LARGEST FIRST)${NC}                    ║"
echo -e "╠════════════════════════════════════════════════════════════════════════════╣"
printf "║ %-3s │ %-50s │ %14s ║\n" "#" "PV NAME" "SIZE"
echo -e "╠════════════════════════════════════════════════════════════════════════════╣"

for ((i = 0; i < ${#PV_ARRAY[@]}; i++)); do
    PV_NAME=$(echo "${PV_ARRAY[$i]}" | cut -d'|' -f1)
    SIZE=$(echo "${PV_ARRAY[$i]}" | cut -d'|' -f2)
    SIZE_GIB=$(printf "%.2f GiB" "${PV_SIZE_GIB_ARRAY[$i]}")

    # Truncate name if it is too long
    if [ ${#PV_NAME} -gt 50 ]; then
        PV_NAME="${PV_NAME:0:47}..."
    fi

    printf "║ %-3d │ %-50s │ ${YELLOW}%14s${NC} ║\n" $((i + 1)) "$PV_NAME" "$SIZE_GIB"
done

echo -e "╚════════════════════════════════════════════════════════════════════════════╝"

# Format result (remove potential spaces and ensure correct format)
TOTAL_REQUESTED_GI=$(printf "%.2f" $TOTAL_REQUESTED_GI 2>/dev/null || echo "$TOTAL_REQUESTED_GI")
TOTAL_PV_COUNT=$(echo "$PV_DATA" | wc -l)

print_success "Total Portworx PVs found: $TOTAL_PV_COUNT"
print_success "Total REQUESTED Capacity (Portworx): ${TOTAL_REQUESTED_GI} GiB"

echo -e "\n${BLUE}Press ENTER to continue to Step 2...${NC}"
read -r

################################################################################
# STEP 2: Get Actual Portworx Cluster Usage
################################################################################
print_header "STEP 2: Getting Actual Portworx Cluster Usage"

echo "Locating Portworx pod..."

# Get Portworx pod
PX_POD=$(oc -n portworx get pods -l name=portworx -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)

if [ -z "$PX_POD" ]; then
    print_error "No Portworx pod found in namespace 'portworx'"
    print_info "Trying with kubectl instead of oc..."
    PX_POD=$(kubectl -n portworx get pods -l name=portworx -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)

    if [ -z "$PX_POD" ]; then
        print_error "Could not locate Portworx pod"
        exit 1
    fi
fi

print_success "Portworx pod found: $PX_POD"

echo -e "\nExecuting 'pxctl status'..."

# Execute pxctl status and capture output
PXCTL_OUTPUT=$(oc -n portworx exec -it $PX_POD -- /opt/pwx/bin/pxctl status 2>/dev/null || kubectl -n portworx exec -it $PX_POD -- /opt/pwx/bin/pxctl status 2>/dev/null)

if [ -z "$PXCTL_OUTPUT" ]; then
    print_error "Error executing pxctl status"
    exit 1
fi

# Display full pxctl status output
echo -e "\n${YELLOW}--- pxctl status output ---${NC}"
echo "$PXCTL_OUTPUT"
echo -e "${YELLOW}--- End of output ---${NC}\n"

# Extract capacity values from Global Storage Pool
TOTAL_CAPACITY=$(echo "$PXCTL_OUTPUT" | grep -i "Total Capacity" | grep -oE "[0-9.]+ [GMT]i?B" | head -1)
USED_CAPACITY=$(echo "$PXCTL_OUTPUT" | grep -i "Total Used" | grep -oE "[0-9.]+ [GMT]i?B" | head -1)

if [ -z "$USED_CAPACITY" ] || [ -z "$TOTAL_CAPACITY" ]; then
    print_error "Could not extract used or total capacity from pxctl status"
    print_info "Manually check the 'Global Storage Pool' section in the output above"
    exit 1
fi

# Convert to GiB
convert_to_gib() {
    local INPUT="$1"
    local VALUE=$(echo "$INPUT" | awk '{print $1}')
    local UNIT=$(echo "$INPUT" | awk '{print $2}')

    local RESULT
    case "$UNIT" in
        TiB|Ti)
            RESULT=$(echo "scale=2; $VALUE * 1024" | bc -l)
            ;;
        GiB|Gi|GB)
            RESULT="$VALUE"
            ;;
        MiB|Mi|MB)
            RESULT=$(echo "scale=2; $VALUE / 1024" | bc -l)
            ;;
        TB)
            RESULT=$(echo "scale=2; $VALUE * 1000" | bc -l)
            ;;
        *)
            RESULT="$VALUE"
            ;;
    esac

    # Ensure format with decimal point
    echo "$RESULT" | tr ',' '.'
}

TOTAL_CAPACITY_GI=$(convert_to_gib "$TOTAL_CAPACITY")
USED_CAPACITY_GI=$(convert_to_gib "$USED_CAPACITY")

print_success "Cluster Total Capacity (Global Storage Pool): $TOTAL_CAPACITY ($TOTAL_CAPACITY_GI GiB)"
print_success "ACTUAL USED Capacity (Total Used): $USED_CAPACITY ($USED_CAPACITY_GI GiB)"

echo -e "\n${BLUE}Press ENTER to continue to Step 3...${NC}"
read -r

################################################################################
# STEP 3: Comparison and Conclusion
################################################################################
print_header "STEP 3: Thin Provisioning Analysis"

# Calculate metrics (ensuring correct numeric format)
# Clean and validate values
TOTAL_CAPACITY_GI=$(echo "$TOTAL_CAPACITY_GI" | tr ',' '.' | sed 's/[^0-9.]//g')
USED_CAPACITY_GI=$(echo "$USED_CAPACITY_GI" | tr ',' '.' | sed 's/[^0-9.]//g')
TOTAL_REQUESTED_GI=$(echo "$TOTAL_REQUESTED_GI" | tr ',' '.' | sed 's/[^0-9.]//g')

# Actual utilization rate: (Used / Total Capacity) * 100
UTILIZATION_RATE="0.00"
if (( $(echo "$TOTAL_CAPACITY_GI > 0" | bc -l) )); then
    UTILIZATION_RATE=$(echo "scale=2; ($USED_CAPACITY_GI / $TOTAL_CAPACITY_GI) * 100" | bc -l | tr ',' '.')
fi

# Overprovisioning Ratio: Requested Capacity / Actual Use
OVERPROVISIONING_RATIO="0.00"
if (( $(echo "$USED_CAPACITY_GI > 0" | bc -l) )); then
    OVERPROVISIONING_RATIO=$(echo "scale=2; $TOTAL_REQUESTED_GI / $USED_CAPACITY_GI" | bc -l | tr ',' '.')
fi

# Space Saved: Requested Capacity - Actual Use
SPACE_SAVED=$(echo "scale=2; $TOTAL_REQUESTED_GI - $USED_CAPACITY_GI" | bc -l | tr ',' '.')

# Create comparison table
echo -e "\n╔════════════════════════════════════════════════════════════════╗"
echo -e "║              ${BLUE}THIN vs THICK PROVISIONING COMPARISON${NC}             ║"
echo -e "╠════════════════════════════════════════════════════════════════╣"
printf "║ %-35s │ %22s ║\n" "Metric" "Value"
echo -e "╠════════════════════════════════════════════════════════════════╣"
printf "║ %-35s │ ${YELLOW}%21.2f GiB${NC} ║\n" "Requested Capacity (PVs)" "$TOTAL_REQUESTED_GI"
printf "║ %-35s │ ${GREEN}%21.2f GiB${NC} ║\n" "Actual Pool Usage (Total Used)" "$USED_CAPACITY_GI"
printf "║ %-35s │ ${GREEN}%21.2f GiB${NC} ║\n" "Space Saved" "$SPACE_SAVED"
echo -e "╠════════════════════════════════════════════════════════════════╣"
printf "║ %-35s │ %21.2f %% ║\n" "Actual Utilization Rate" "$UTILIZATION_RATE"
printf "║ %-35s │ %22.2fx ║\n" "Overprovisioning Ratio" "$OVERPROVISIONING_RATIO"
printf "║ %-35s │ ${BLUE}%21.2f GiB${NC} ║\n" "Total Cluster Capacity" "$TOTAL_CAPACITY_GI"
echo -e "╚════════════════════════════════════════════════════════════════╝"

# Conclusion
echo -e "\n${GREEN}╔════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║                          CONCLUSION                             ║${NC}"
echo -e "${GREEN}╚════════════════════════════════════════════════════════════════╝${NC}"

echo -e "\n${YELLOW}Thin Provisioning Demonstration:${NC}"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

# Check for space savings (if Requested Capacity > Actual Use)
if (( $(echo "$SPACE_SAVED > 0" | bc -l) )); then
    echo -e "✓ The total requested capacity for all PVs is ${YELLOW}${TOTAL_REQUESTED_GI} GiB${NC}."
    echo -e "✓ However, the actual storage utilization in the Portworx pool"
    echo -e "  is only ${GREEN}${USED_CAPACITY_GI} GiB${NC}."
    echo -e "✓ The total Portworx cluster capacity is ${BLUE}${TOTAL_CAPACITY_GI} GiB${NC}."
    echo -e "✓ Cluster utilization rate: ${GREEN}${UTILIZATION_RATE}%${NC}"
    echo -e "\n${GREEN}✓ THIN PROVISIONING CONFIRMED!${NC}"
    echo -e "\nThis discrepancy proves that the PVs were dynamically provisioned"
    echo -e "(thin provisioned), allocating space only for written data,"
    echo -e "instead of allocating the full requested size at creation time."
    echo -e "\n${GREEN}Saved ${SPACE_SAVED} GiB (${OVERPROVISIONING_RATIO}x overprovisioning)${NC}"
else
    echo -e "${YELLOW}⚠ The requested capacity (${TOTAL_REQUESTED_GI} GiB) is less than or equal to the actual use (${USED_CAPACITY_GI} GiB).${NC}"
    echo -e "This might indicate that:"
    echo -e "  • The volumes are being used near their requested capacity"
    echo -e "  • Replicas are configured (which multiplies the actual usage)"
    echo -e "  • Replication factors are affecting the calculation"
    echo -e "\n${BLUE}Even so, thin provisioning is active, as the cluster has"
    echo -e "total capacity of ${TOTAL_CAPACITY_GI} GiB and is using ${USED_CAPACITY_GI} GiB (${UTILIZATION_RATE}%).${NC}"
fi

echo -e "\n${BLUE}════════════════════════════════════════════════════════════════${NC}"
print_success "Script finished successfully!"
echo -e "${BLUE}════════════════════════════════════════════════════════════════${NC}\n"