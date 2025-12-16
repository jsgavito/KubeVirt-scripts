#!/bin/bash

# --- Configuration ---
VM_COUNT=10
NAMESPACE="kubevirt-vms"
OS_IMAGE_NAME="fedora"

# Number of additional data disks and their size
NUM_DISKS=50
DISK_SIZE="10Gi"

# IMPORTANT: Replace this with a valid StorageClass from your cluster
STORAGE_CLASS="px-rwx-kubevirt"

# --- Helper function to generate DataVolume templates for the 50 disks ---
generate_dv_templates() {
  local vm_name=$1
  for j in $(seq 1 $NUM_DISKS); do
    cat <<EOD
  - metadata:
      name: ${vm_name}-data-disk-${j}
    spec:
      source:
        blank: {}
      pvc:
        accessModes:
          - ReadWriteOnce
        resources:
          requests:
            storage: ${DISK_SIZE}
        storageClassName: ${STORAGE_CLASS}
        volumeMode: Block
EOD
  done
}

# --- Helper function to generate disk devices ---
generate_disk_devices() {
  for j in $(seq 1 $NUM_DISKS); do
    cat <<EOD
            - name: data-disk-${j}
              disk:
                bus: virtio
EOD
  done
}

# --- Helper function to generate volume mounts ---
generate_volume_mounts() {
  local vm_name=$1
  for j in $(seq 1 $NUM_DISKS); do
    cat <<EOD
        - name: data-disk-${j}
          dataVolume:
            name: ${vm_name}-data-disk-${j}
EOD
  done
}

# --- Namespace Creation ---
echo "Checking if namespace '$NAMESPACE' exists..."
if ! kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
  echo "Namespace '$NAMESPACE' not found. Creating it..."
  kubectl create namespace "$NAMESPACE"
else
  echo "Namespace '$NAMESPACE' already exists. Continuing."
fi
echo "---"

# --- Main Loop ---
echo "Starting to create $VM_COUNT virtual machines, each with $NUM_DISKS additional disks..."

for i in $(seq 1 $VM_COUNT)
do
  VM_NAME="test-vm-multidisk-$i"
  echo "--- Creating VM: $VM_NAME ---"

  # Generate the YAML manifest by calling the helper functions
  cat <<EOF | kubectl apply -n $NAMESPACE -f -
apiVersion: kubevirt.io/v1
kind: VirtualMachine
metadata:
  name: ${VM_NAME}
  labels:
    app: ${VM_NAME}
spec:
  dataVolumeTemplates:
  - metadata:
      name: ${VM_NAME}-boot-disk
    spec:
      sourceRef:
        kind: DataSource
        name: "${OS_IMAGE_NAME}"
        namespace: "openshift-virtualization-os-images"
      pvc:
        accessModes:
          - ReadWriteOnce
        resources:
          requests:
            storage: "35Gi"
        storageClassName: ${STORAGE_CLASS}
        volumeMode: Block
$(generate_dv_templates "$VM_NAME")
  runStrategy: Always
  template:
    metadata:
      labels:
        kubevirt.io/domain: ${VM_NAME}
    spec:
      domain:
        resources:
          requests:
            memory: "2Gi"
            cpu: "1"
        devices:
          disks:
            - bootOrder: 1
              name: boot-disk
              disk:
                bus: virtio
            - name: cloudinitdisk
              disk:
                bus: virtio
$(generate_disk_devices)
          interfaces:
          - name: default
            masquerade: {}
      networks:
      - name: default
        pod: {}
      volumes:
        - name: boot-disk
          dataVolume:
            name: ${VM_NAME}-boot-disk
        - name: cloudinitdisk
          cloudInitNoCloud:
            userData: |
              #cloud-config
              user: fedora
              password: fedora
              chpasswd: { expire: False }
$(generate_volume_mounts "$VM_NAME")
EOF

  if [ $? -eq 0 ]; then
    echo "Successfully submitted manifest for ${VM_NAME}."
  else
    echo "Error submitting manifest for ${VM_NAME}."
  fi
done

echo "---"
echo "Script finished."







#kubectl get pvc -n kubevirt-vms --no-headers | wc -l
