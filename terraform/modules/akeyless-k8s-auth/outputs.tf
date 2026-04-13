output "auth_method_access_id" {
  description = "Access ID of the created Kubernetes auth method"
  value       = akeyless_auth_method_k8s.this.access_id
}

output "auth_method_path" {
  description = "Full path of the auth method in Akeyless"
  value       = akeyless_auth_method_k8s.this.name
}

output "role_name" {
  description = "Full path of the created Akeyless role"
  value       = akeyless_role.eso_role.name
}
