#!/bin/bash

# --- Configuration ---
VM_COUNT=10
NAMESPACE="kubevirt-vms"

# URL for a raw or qcow2 disk image (not a container image)
IMAGE_URL="https://download.fedoraproject.org/pub/fedora/linux/releases/39/Cloud/x86_64/images/Fedora-Cloud-Base-39-1.5.x86_64.qcow2"

# IMPORTANT: Replace this with a valid StorageClass from your cluster
STORAGE_CLASS="px-rwx-kubevirt" 

# --- Main Loop ---
echo "Starting to create $VM_COUNT virtual machines with persistent DataVolumes..."
 
#!/bin/bash

# --- Configuration ---
VM_COUNT=10
NAMESPACE="kubevirt-vms-test"

# NEW: The name of the default OS image DataSource to clone.
# Common options: "rhel9", "centos-stream9", "fedora", "win2k22"
# Use 'kubectl get ds -n openshift-virtualization-os-images' to see all available images.
OS_IMAGE_NAME="fedora"

# --- Namespace Creation ---
echo "Checking if namespace '$NAMESPACE' exists..."
if ! kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
  echo "Namespace '$NAMESPACE' not found. Creating it..."
  kubectl create namespace "$NAMESPACE"
  if [ $? -eq 0 ]; then
    echo "Namespace '$NAMESPACE' created successfully."
  else
    echo "Error: Failed to create namespace '$NAMESPACE'. Exiting."
    exit 1
  fi
else
  echo "Namespace '$NAMESPACE' already exists. Continuing."
fi
echo "---"


# --- Main Loop ---
echo "Starting to create $VM_COUNT virtual machines from the '${OS_IMAGE_NAME}' DataSource..."

for i in $(seq 1 $VM_COUNT)
do
  VM_NAME="test-vm-persistent-$i"
  echo "--- Creating VM: $VM_NAME ---"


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
      creationTimestamp: null
      name: ${VM_NAME}-disk
    spec:
      # This tells CDI to find and clone the specified default OS image.
      sourceRef:
        kind: DataSource
        name: "${OS_IMAGE_NAME}"
        namespace: "openshift-virtualization-os-images"
      storage:
        resources:
          requests:
            storage: "33Gi" # Increased size for a more realistic OS install
        storageClassName: ${STORAGE_CLASS}
        volumeMode: Block
  
  running: true    #runStrategy:Always
  template:
    metadata:
      annotations:
        vm.kubevirt.io/flavor: small
        vm.kubevirt.io/os: ${OS_IMAGE_NAME}
        vm.kubevirt.io/workload: server
      labels:
        kubevirt.io/domain: ${VM_NAME}
    spec:
      domain:
        resources:
          requests:
            memory: "2Gi" # Increased memory
            cpu: "1"
        devices:
          disks:
            - bootOrder: 1
              name: datavolumedisk
              disk:
                bus: virtio
            - bootOrder: 2
              name: cloudinitdisk
              disk:
                bus: virtio
          interfaces:
          - name: default
            masquerade: {}
      networks:
      - name: default
        pod: {}
      volumes:
        - name: rootdisk
          dataVolume:
            name: ${VM_NAME}-disk
        - name: cloudinitdisk
          cloudInitNoCloud:
            # NOTE: The default user/pass for these images is often set
            # via a BuildConfig and may vary. Using cloud-init ensures
            # you have a known user. For Fedora, the default user is 'fedora'.
            userData: |
              #cloud-config
              user: fedora
              password: fedora
              chpasswd: { expire: False }

              # This section creates a unique file in each VM
              write_files:
                - path: /LocalFiles/vm_info.txt
                  permissions: '0644'
                  content: |
                    Hello! This is VM number ${i}.
                    My full name is ${VM_NAME}.

            
EOF

  if [ $? -eq 0 ]; then
    echo "Successfully submitted manifest for ${VM_NAME}."
  else
    echo "Error submitting manifest for ${VM_NAME}."
  fi
done

echo "---"
echo "Script finished. Cloning from a DataSource is typically very fast."
echo "Check DataVolume status with: kubectl get dv -n $NAMESPACE"
echo "Check VM status with: kubectl get vm -n $NAMESPACE" 