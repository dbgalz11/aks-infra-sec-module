terraform {
  # 1.9 is the first version where a variable's validation can read other variables.
  # This module uses that to refuse bad combinations at plan time (DESIGN.md §3).
  required_version = ">= 1.9"

  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
      # 5.13 is the oldest version tested on a real cluster (v0.1's settings).
      # v0.2's settings were run on 5.15.0. 6.0 may change arguments, so it
      # stays out until it's tested.
      version = ">= 5.13, < 6.0"
    }
  }
}
