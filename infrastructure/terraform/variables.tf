variable "location" {
  type    = string
  default = "swedencentral"
}

variable "project_name" {
  type    = string
  default = "taskflow"
}

variable "vm_size" {
  type    = string
  default = "Standard_B4as_v2"
  validation {
    condition     = var.vm_size == "Standard_B4as_v2"
    error_message = "Le projet utilise uniquement la taille Azure autorisée."
  }
}

variable "admin_username" {
  type    = string
  default = "azureuser"
}
variable "ssh_source_ip" {
  type = string
  validation {
    condition     = can(regex("^[0-9.]+/32$", var.ssh_source_ip)) && can(cidrhost(var.ssh_source_ip, 0))
    error_message = "Utiliser une adresse IPv4 individuelle au format CIDR /32."
  }
}

variable "ssh_public_key" {
  type = string
}

variable "api_source_ranges" {
  type    = list(string)
  default = []
  validation {
    condition     = alltrue([for range in var.api_source_ranges : can(regex("^[0-9.]+/32$", range)) && can(cidrhost(range, 0))])
    error_message = "Fournir uniquement des adresses IPv4 /32 pour l'API Kubernetes."
  }
}
