resource "azurerm_resource_group" "main" {
  name     = "${var.project_name}-rg"
  location = var.location

  tags = {
    Project     = "TaskFlow"
    ManagedBy   = "Terraform"
    Environment = "Academic"
  }
}
module "network" {
  source              = "./modules/network"
  resource_group_name = azurerm_resource_group.main.name
  location            = var.location
  ssh_source_ip       = var.ssh_source_ip
  api_source_ranges   = var.api_source_ranges
}

module "compute" {
  source              = "./modules/compute"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  subnet_id           = module.network.subnet_id
  vm_size             = var.vm_size
  admin_username      = var.admin_username
  ssh_public_key      = var.ssh_public_key
}

output "public_ip" {
  value = module.compute.public_ip
}
