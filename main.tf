terraform {
  required_providers {
    yandex = {
      source  = "yandex-cloud/yandex"
      version = "~>0.174.0"
    }
  }
}
provider "yandex" {
  token     = "<yours token>"
  cloud_id  = "<yours cloud_id>"
  folder_id = "<yours folder_id>"
  zone      = "ru-central1-b"
}

data "yandex_compute_image" "image_ubuntu" {
  family = "ubuntu-2204-lts"
}

resource "yandex_vpc_network" "network" {
  name = "swarm-network"
}

resource "yandex_vpc_subnet" "subnet-1" {
  name           = "subnet1"
  zone           = "ru-central1-a"
  network_id     = yandex_vpc_network.network.id
  v4_cidr_blocks = ["192.168.10.0/24"]
}

# VM Instance manager
resource "yandex_compute_instance" "vm-manager" {
  name = "swarmmanager1"
  hostname = "swarmmanager1"

  resources {
    cores  = 2
    memory = 2
  }

  scheduling_policy {
      preemptible  = true
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.image_ubuntu.id
    }
  }

  network_interface {
    subnet_id = yandex_vpc_subnet.subnet-1.id
    nat       = true
  }

  metadata = {
    ssh-keys = "./ssh1.pub"
  }
}

# VM Instance worker
resource "yandex_compute_instance" "vm-worker" {
  name = "swarmworker1"
  hostname = "swarmworker1"

  resources {
    cores  = 2
    memory = 2
  }

  scheduling_policy {
      preemptible  = true
  }

  boot_disk {
    initialize_params {
      image_id = data.yandex_compute_image.image_ubuntu.id
    }
  }

  network_interface {
    subnet_id = yandex_vpc_subnet.subnet-1.id
    nat       = true
  }

  metadata = {
    ssh-keys = "./ssh1.pub"
  }
}

# The Provisioner
resource "null_resource" "docker-swarm-manager-init" {
  depends_on = [yandex_compute_instance.vm-manager]
  connection {
    user        = "root"
    private_key = "./ssh1.key"
    host        = yandex_compute_instance.vm-manager.network_interface.0.nat_ip_address
  }

  provisioner "file" {
    source      = "./docker-compose.yml"
    destination = "~/docker-compose.yml"
  }

  provisioner "remote-exec" {
    inline = [
      "curl -fsSL https://get.docker.com | sh",
      "sudo usermod -aG docker $USER",
      "sudo apt install -y docker-compose",
      "sudo docker swarm init",
      "sleep 10",
      "echo COMPLETED"
    ]
  }
}

resource "null_resource" "docker-swarm-manager-join" {
  depends_on = [yandex_compute_instance.vm-manager, null_resource.docker-swarm-manager-init]
  connection {
    user        = "root"
    private_key = "./ssh1.key"
    host        = yandex_compute_instance.vm-manager.network_interface.0.nat_ip_address
  }

  provisioner "local-exec" {
    command = "TOKEN=$(ssh -i ./ssh1.key -o StrictHostKeyChecking=no root@${yandex_compute_instance.vm-manager.network_interface.0.nat_ip_address} docker swarm join-token -q worker); echo \"#!/usr/bin/env bash\nsudo docker swarm join --token $TOKEN ${yandex_compute_instance.vm-manager.network_interface.0.nat_ip_address}:2377\nexit 0\" >| join.sh"
  }
}

resource "null_resource" "docker-swarm-worker-join" {
  depends_on = [yandex_compute_instance.vm-worker]
  connection {
    user        = "root"
    private_key = "./ssh1.key"
    host        = yandex_compute_instance.vm-manager.network_interface.0.nat_ip_address
  }

  provisioner "file" {
    source      = "./join.sh"
    destination = "~/join.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "curl -fsSL https://get.docker.com | sh",
      "sudo usermod -aG docker $USER",
      "chmod +x ~/join.sh",
      "~/join.sh"
    ]
  }
}
