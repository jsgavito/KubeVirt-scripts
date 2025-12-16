#!/bin/bash

# --- Configuration ---
NAMESPACE="fio-vms-test"
OS_IMAGE_NAME="fedora"

# Define the two different StorageClasses
STORAGE_CLASS_1="px-rwx-block-kubevirt"
STORAGE_CLASS_2="px-rwx-block-bwlimited"

# --- Namespace Creation ---
echo "Checking if namespace '$NAMESPACE' exists..."
if ! kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
  echo "Namespace '$NAMESPACE' not found. Creating it..."
  kubectl create namespace "$NAMESPACE"
else
  echo "Namespace '$NAMESPACE' already exists. Continuing."
fi
echo "---"

# --- Create VM 1 ---
VM_NAME_1="vm1-fio-tester-unlimited"
echo "Starting to create VM 1: '$VM_NAME_1' with StorageClass '$STORAGE_CLASS_1'..."

cat <<EOF | kubectl apply -n $NAMESPACE -f -
apiVersion: kubevirt.io/v1
kind: VirtualMachine
metadata:
  name: ${VM_NAME_1}
  labels:
    app: ${VM_NAME_1}
spec:
  dataVolumeTemplates:
  - metadata:
      name: ${VM_NAME_1}-disk
    spec:
      sourceRef:
        kind: DataSource
        name: "${OS_IMAGE_NAME}"
        namespace: "openshift-virtualization-os-images"
      storage:
        resources:
          requests:
            storage: "35Gi"
        storageClassName: ${STORAGE_CLASS_1}
        volumeMode: Block

  runStrategy: Always
  template:
    metadata:
      labels:
        kubevirt.io/domain: ${VM_NAME_1}
    spec:
      domain:
        resources:
          requests:
            memory: "2Gi"
            cpu: "2"
        devices:
          disks:
            - name: datavolumedisk
              disk:
                bus: virtio
            - name: cloudinitdisk
              disk:
                bus: virtio
          interfaces:
          - name: default
            masquerade: {}
      networks:
      - name: default
        pod: {}
      volumes:
        - name: datavolumedisk
          dataVolume:
            name: ${VM_NAME_1}-disk
        - name: cloudinitdisk
          cloudInitNoCloud:
            userData: |
              #cloud-config
              user: fedora
              password: fedora
              chpasswd: { expire: False }
              runcmd:
                - 'sudo dnf install -y fio'
              write_files:
                - path: /home/fedora/run_fio_test.sh
                  permissions: '0755'
                  content: |
                    #!/bin/bash
                    sudo fio --name=write_iops_test --ioengine=libaio --rw=write --bs=4k --iodepth=32 --numjobs=4 --size=1G --time_based --runtime=180 --group_reporting --filename=/mnt/testfile
                - path: /home/fedora/run_fio_1024IOPS.sh
                  permissions: '0755'
                  content: |
                    #!/bin/bash
                    sudo fio --name=verify_read_throttle \
                    --ioengine=libaio \
                    --direct=1 \
                    --rw=randread \
                    --bs=4k \
                    --size=2G \
                    --numjobs=8 \
                    --iodepth=128 \
                    --group_reporting \
                    --runtime=600 \
                    --filename=/mnt/testfile
                - path: /home/fedora/run_fio_steadyIOPS.sh
                  permissions: '0755'
                  content: |
                    #!/bin/bash
                    sudo fio --name=steady_iops_test \
                    --ioengine=libaio \
                    --direct=1 \
                    --rw=randread \
                    --bs=4k \
                    --size=2G \
                    --numjobs=4 \
                    --iodepth=32 \
                    --rate_iops=10000 \
                    --group_reporting \
                    --runtime=1200 \
                    --time_based \
                    --filename=/mnt/testfile
EOF
echo "---"

# --- Create VM 2 ---
VM_NAME_2="vm2-fio-tester-limited"
echo "Starting to create VM 2: '$VM_NAME_2' with StorageClass '$STORAGE_CLASS_2'..."

cat <<EOF | kubectl apply -n $NAMESPACE -f -
apiVersion: kubevirt.io/v1
kind: VirtualMachine
metadata:
  name: ${VM_NAME_2}
  labels:
    app: ${VM_NAME_2}
spec:
  dataVolumeTemplates:
  - metadata:
      name: ${VM_NAME_2}-disk
    spec:
      sourceRef:
        kind: DataSource
        name: "${OS_IMAGE_NAME}"
        namespace: "openshift-virtualization-os-images"
      storage:
        resources:
          requests:
            storage: "35Gi"
        storageClassName: ${STORAGE_CLASS_2}
        volumeMode: Block

  runStrategy: Always
  template:
    metadata:
      labels:
        kubevirt.io/domain: ${VM_NAME_2}
    spec:
      domain:
        resources:
          requests:
            memory: "2Gi"
            cpu: "2"
        devices:
          disks:
            - name: datavolumedisk
              disk:
                bus: virtio
            - name: cloudinitdisk
              disk:
                bus: virtio
          interfaces:
          - name: default
            masquerade: {}
      networks:
      - name: default
        pod: {}
      volumes:
        - name: datavolumedisk
          dataVolume:
            name: ${VM_NAME_2}-disk
        - name: cloudinitdisk
          cloudInitNoCloud:
            userData: |
              #cloud-config
              user: fedora
              password: fedora
              chpasswd: { expire: False }
              runcmd:
                - 'sudo dnf install -y fio'
              write_files:
                - path: /home/fedora/run_fio_test.sh
                  permissions: '0755'
                  content: |
                    #!/bin/bash
                    sudo  fio --name=write_iops_test --ioengine=libaio --rw=write --bs=4k --iodepth=32 --numjobs=4 --size=1G --time_based --runtime=120 --group_reporting --filename=/mnt/testfile
                - path: /home/fedora/run_fio_1024IOPS.sh
                  permissions: '0755'
                  content: |
                    #!/bin/bash
                    sudo fio --name=verify_read_throttle \
                    --ioengine=libaio \
                    --direct=1 \
                    --rw=randread \
                    --bs=4k \
                    --size=2G \
                    --numjobs=8 \
                    --iodepth=128 \
                    --group_reporting \
                    --runtime=600 \
                    --filename=/mnt/testfile



EOF
echo "---"
echo "Script finished."