# Secret Management

This document covers patterns for creating ExternalSecrets, RBAC mapping strategies, and best practices for managing secrets at scale.

## ExternalSecret Patterns

### Static Secrets

Static secrets are the most common type -- API keys, database passwords, configuration values:

```yaml
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: app-database-credentials
  namespace: my-app
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: akeyless
    kind: ClusterSecretStore
  target:
    name: app-database-credentials
    creationPolicy: Owner
    deletionPolicy: Retain
  data:
    - secretKey: username
      remoteRef:
        key: /production/my-app/db-username
    - secretKey: password
      remoteRef:
        key: /production/my-app/db-password
    - secretKey: connection-string
      remoteRef:
        key: /production/my-app/db-connection-string
```

### Dynamic Secrets

Dynamic secrets are generated on-demand by Akeyless (e.g., temporary database credentials):

```yaml
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: app-dynamic-db-creds
  namespace: my-app
spec:
  refreshInterval: 30m
  secretStoreRef:
    name: akeyless
    kind: ClusterSecretStore
  target:
    name: app-dynamic-db-creds
    creationPolicy: Owner
  data:
    - secretKey: credentials
      remoteRef:
        key: /dynamic-secrets/production/my-app-postgres
```

> **Warning:** Set `refreshInterval` shorter than the dynamic secret's TTL to ensure credentials are rotated before expiry. For example, if the dynamic secret TTL is 1 hour, set `refreshInterval: 30m`.

### Rotated Secrets

Rotated secrets are managed by Akeyless' automatic rotation:

```yaml
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: app-rotated-api-key
  namespace: my-app
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: akeyless
    kind: ClusterSecretStore
  target:
    name: app-rotated-api-key
    creationPolicy: Owner
  data:
    - secretKey: api-key
      remoteRef:
        key: /rotated-secrets/production/third-party-api-key
```

### Templated Secrets

Use templates to format secret values into configuration files:

```yaml
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: app-config
  namespace: my-app
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: akeyless
    kind: ClusterSecretStore
  target:
    name: app-config
    creationPolicy: Owner
    template:
      engineVersion: v2
      data:
        config.yaml: |
          database:
            host: "{{ .db_host }}"
            port: {{ .db_port }}
            username: "{{ .db_username }}"
            password: "{{ .db_password }}"
          api:
            key: "{{ .api_key }}"
  data:
    - secretKey: db_host
      remoteRef:
        key: /production/my-app/db-host
    - secretKey: db_port
      remoteRef:
        key: /production/my-app/db-port
    - secretKey: db_username
      remoteRef:
        key: /production/my-app/db-username
    - secretKey: db_password
      remoteRef:
        key: /production/my-app/db-password
    - secretKey: api_key
      remoteRef:
        key: /production/my-app/api-key
```

### TLS Certificates

For TLS certificates stored in Akeyless:

```yaml
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: app-tls-cert
  namespace: my-app
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: akeyless
    kind: ClusterSecretStore
  target:
    name: app-tls-cert
    creationPolicy: Owner
    template:
      type: kubernetes.io/tls
      data:
        tls.crt: "{{ .cert }}"
        tls.key: "{{ .key }}"
  data:
    - secretKey: cert
      remoteRef:
        key: /certificates/production/my-app-tls-cert
    - secretKey: key
      remoteRef:
        key: /certificates/production/my-app-tls-key
```

## RBAC Mapping Model

A well-structured RBAC model maps organizational identity (AD groups, teams) to Akeyless access policies, which in turn control what K8s workloads can access.

```mermaid
%%{init: {'theme': 'neutral'}}%%
graph LR
    subgraph "Identity Layer"
        AD1["AD Group:<br/>Platform-Admins"]
        AD2["AD Group:<br/>App-Team-A"]
        AD3["AD Group:<br/>App-Team-B"]
    end

    subgraph "Akeyless RBAC"
        R1["Role:<br/>platform-admin-role<br/>(full read/write)"]
        R2["Role:<br/>app-a-production-role<br/>(read /production/app-a/*)"]
        R3["Role:<br/>app-b-production-role<br/>(read /production/app-b/*)"]
        R4["Role:<br/>app-a-staging-role<br/>(read /staging/app-a/*)"]
    end

    subgraph "K8s Access Rules"
        SA1["ESO SA<br/>(ns: app-a)"]
        SA2["ESO SA<br/>(ns: app-b)"]
        SA3["ESO SA<br/>(ns: app-a-staging)"]
    end

    subgraph "Secret Paths"
        S1["/production/app-a/*"]
        S2["/production/app-b/*"]
        S3["/staging/app-a/*"]
        S4["/shared/certificates/*"]
    end

    AD1 --> R1
    AD2 --> R2
    AD2 --> R4
    AD3 --> R3
    R1 --> S1
    R1 --> S2
    R1 --> S3
    R1 --> S4
    R2 --> S1
    R3 --> S2
    R4 --> S3
    SA1 --> R2
    SA2 --> R3
    SA3 --> R4
```

### RBAC Strategy: One Role per Application per Environment

The recommended pattern is:

1. **One Akeyless auth method per cluster** (created during cluster onboarding).
2. **One Akeyless role per application per environment** (e.g., `app-a-production-role`).
3. **Sub-claims** on the role-auth-method association to restrict by K8s namespace and ServiceAccount.

```bash
# Create the role
akeyless create-role --name "/k8s-roles/app-a-production-role"

# Grant read access to the application's secret path
akeyless set-role-rule \
  --role-name "/k8s-roles/app-a-production-role" \
  --path "/production/app-a/*" \
  --capability read \
  --capability list

# Associate with the cluster's auth method, restricted to the app's namespace
akeyless assoc-role-am \
  --role-name "/k8s-roles/app-a-production-role" \
  --am-name "/k8s-auth/prod-rke-us-east" \
  --sub-claims "namespace=app-a"
```

### Using Namespace-Scoped SecretStores for Strict Isolation

For strict multi-tenancy, use namespace-scoped `SecretStore` instead of `ClusterSecretStore`:

```yaml
apiVersion: external-secrets.io/v1beta1
kind: SecretStore
metadata:
  name: akeyless-app-a
  namespace: app-a
spec:
  provider:
    akeyless:
      akeylessGWApiURL: "https://<GATEWAY_URL>:8081"
      authSecretRef:
        kubernetesAuth:
          accessID: "<APP_A_AUTH_METHOD_ACCESS_ID>"
          k8sConfName: "/k8s-auth/prod-rke-us-east"
          serviceAccountRef:
            name: "app-a-eso-sa"
            namespace: "app-a"
```

This requires a dedicated ServiceAccount per namespace with its own role association in Akeyless.

## Secret Path Organization

### Recommended Hierarchy

```
/
├── production/
│   ├── app-a/
│   │   ├── db-password
│   │   ├── db-username
│   │   └── api-key
│   ├── app-b/
│   │   ├── db-password
│   │   └── redis-url
│   └── shared/
│       ├── tls-cert
│       └── tls-key
├── staging/
│   ├── app-a/
│   │   ├── db-password
│   │   └── api-key
│   └── app-b/
│       └── db-password
├── dynamic-secrets/
│   ├── production/
│   │   └── app-a-postgres
│   └── staging/
│       └── app-a-postgres
└── rotated-secrets/
    └── production/
        └── third-party-api-key
```

### Naming Conventions

| Element | Convention | Example |
|---|---|---|
| Secret path | `/<env>/<app>/<secret-name>` | `/production/payments/db-password` |
| Auth method | `/k8s-auth/<cluster-name>` | `/k8s-auth/prod-gke-us-central` |
| Role | `/k8s-roles/<app>-<env>-role` | `/k8s-roles/payments-production-role` |
| ExternalSecret name | `<app>-<purpose>` | `payments-db-credentials` |
| K8s Secret name | Match ExternalSecret name | `payments-db-credentials` |

## Best Practices

### Refresh Intervals

| Secret Type | Recommended Interval | Rationale |
|---|---|---|
| Static secrets | 5m - 15m | Balance between freshness and API load |
| Dynamic secrets | TTL / 2 | Ensure rotation before expiry |
| Rotated secrets | 5m | Pick up rotations quickly |
| Certificates | 1h | Certificates change infrequently |

### Deletion Policies

| Policy | Behavior | Use Case |
|---|---|---|
| `Owner` (default) | K8s Secret is deleted when ExternalSecret is deleted | Most applications |
| `Retain` | K8s Secret persists after ExternalSecret deletion | Safety-critical applications, avoid accidental deletion |
| `Merge` | ESO merges data into an existing Secret | Adding keys to a Secret managed by another controller |

### Labels and Annotations

Apply consistent labels to all ESO resources for discoverability:

```yaml
metadata:
  labels:
    app.kubernetes.io/managed-by: external-secrets
    app.kubernetes.io/part-of: akeyless-integration
    environment: production
    team: platform
```

## Next Steps

- [Pipeline Automation](08-pipeline-automation.md) -- automate ExternalSecret creation in CI/CD
- [Migration from Vault](09-migration-from-vault.md) -- migrate existing Vault-based secrets to Akeyless
