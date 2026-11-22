resource "proxmox_vm_qemu" "homelab" {
  target_node        = "proxmox"
  name               = "homelab"
  vmid               = 100
  clone              = var.vm_clone
  start_at_node_boot = true
  os_type            = "cloud-init"

  # Protege contra remover a VM e os discos no lado do Proxmox.
  protection = true

  cpu {
    cores = 6
  }
  memory = 12288

  # Ordem alfanumérica de slot (ide2, scsi0, scsi1) para bater com o state.
  # O provider compara os disk blocks por posição.
  disk {
    slot    = "ide2"
    storage = "local-lvm"
    type    = "cloudinit"
  }
  disk {
    slot    = "scsi0"
    size    = "32G"
    storage = "local-lvm"
    type    = "disk"
    format  = "raw"
  }
  # Disco dedicado ao Immich (library + postgres). Fora do vzdump.
  disk {
    slot    = "scsi1"
    size    = "300G"
    storage = "local-lvm"
    type    = "disk"
    backup  = false
    discard = true
  }

  network {
    id     = 0
    model  = "virtio"
    bridge = "vmbr0"
  }

  ipconfig0 = "ip=192.168.1.225/24,gw=192.168.1.1"
  sshkeys   = var.ssh_public_key
  ciuser    = "ubuntu"
  scsihw    = "virtio-scsi-pci"

  # Bloco presente no state com defaults (-1). Vazio = mantém os defaults.
  startup_shutdown {}

  # Impede terraform destroy / recriação da VM (perda de dados).
  lifecycle {
    prevent_destroy = true
  }
}
