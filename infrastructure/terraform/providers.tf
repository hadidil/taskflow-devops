terraform {
  required_version = ">= 1.6.0"
  backend "azurerm" {
    use_azuread_auth = true
    use_cli          = true
    container_name   = "tfstate"
    key              = "taskflow.tfstate"
  }

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
}

provider "azurerm" {
  features {}
  resource_provider_registrations = "none"
}
