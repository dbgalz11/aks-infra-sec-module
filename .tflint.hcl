# The terraform ruleset ships inside tflint, so this needs no plugin download.
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}
