# Infra — Kubernetes Platform on Proxmox

![Kubernetes](https://img.shields.io/badge/Kubernetes-kubeadm%20v1.38-326ce5)
![CNI](https://img.shields.io/badge/CNI-Cilium%201.20-2453ff)
![IaC](https://img.shields.io/badge/IaC-Terraform%20%7C%20Ansible-7b42bc)
![Storage](https://img.shields.io/badge/Storage-NFS%20%7C%20Garage-3269a1)

A Kubernetes lab platform on Proxmox: 3 control-plane + 3 worker VMs on Debian 13 running a **vanilla kubeadm cluster** (Kubernetes v1.38, embedded etcd quorum), a HAProxy LB endpoint in front of the API (`:6443` TCP passthrough to every control plane), containerd 2.x + crun, **Cilium** CNI (eBPF, `ipam.mode=kubernetes`) with Hubble observability + UI, NFS + Garage (S3) storage on a super-node, and phased security hardening.

Terraform clones VMs from template VMs and renders the Ansible inventory and HAProxy config; Ansible owns all software state. `terraform apply` builds the platform, `terraform destroy` tears it down.

Beyond the on-prem cluster the repo also carries the public **AWS edge** (`aws/` — CloudFront + S3 + ACM in front of the on-premise ingress, state on HCP workspace `aws`) plus early **Azure** and **GCP** scaffolding (`azure/`, `gcp/`).

## Architecture

```mermaid
architecture-beta
  group devops(internet)[External]
    service usr(internet)[External Traffic] in devops

  group k8s_layer(cloud)[Kubernetes Cluster - Microdervices and Platform]
    service ing(internet)[Gateway API] in k8s_layer
    service fe(server)[Frontend Apps] in k8s_layer
    service be(server)[Backend APIs] in k8s_layer
    service obs(database)[Monitoring and DB] in k8s_layer

  group pm_01(cloud)[PROXMOX-01 VMs]
    service c_a(server)[controlplane-01] in pm_01
    service w_a(server)[workernode-01] in pm_01

  group pm_02(cloud)[PROXMOX-02 VMs]
    service c_b(server)[controlplane-02] in pm_02
    service w_b(server)[workernode-02] in pm_02

  group pm_03(cloud)[PROXMOX-03 VMs]
    service c_c(server)[controlplane-03] in pm_03
    service w_c(server)[workernode-03] in pm_03

  group pm_04(cloud)[PROXMOX-04 VMs]
    service l_a(server)[Load-balancer] in pm_04

  group vm(cloud)[Virtualization]
    service pm_a(server)[PROXMOX-01] in vm
    service pm_b(server)[PROXMOX-02] in vm
    service pm_c(server)[PROXMOX-03] in vm
    service pm_d(server)[PROXMOX-04] in vm
    
  %% Layer 1 -> Layer 2 (DevOps & Traffic flow into K8s)
  usr:B --> T:ing

  %% Layer 2 internal flow (Inside K8s Cluster)
  ing:R --> L:fe
  fe:R --> L:be
  be:R -- L:obs

  %% Layer 2 -> Layer 3 (K8s Cluster runs on VM Nodes)
  ing{group}:B --> T:c_a{group}
  fe{group}:B --> T:c_b{group}
  be{group}:B --> T:c_c{group}
  obs{group}:B --> T:l_a{group}

  %% Layer 3 internal stack (VMs inside each Proxmox host)
  c_a:B -- T:w_a
  c_b:B -- T:w_b
  c_c:B -- T:w_c

  %% Layer 3 -> Layer 4 (VMs mapped to physical Proxmox servers)
  w_a{group}:B --> T:pm_a
  w_b{group}:B --> T:pm_b
  w_c{group}:B --> T:pm_c
  l_a{group}:B --> T:pm_d

  %% Layer
```

### Node roles

| Role (terraform → inventory group) | Runs | Default spec |
|---|---|---|
| `super` → `[load_balance]` | HAProxy (L7 LB, syslog relay, **kubeadm API LB `:6443`**), NFS server, Garage (S3) | 2 vCPU, 4 GB RAM, 32 GB disk |
| `master` → `[controlplan]` | kubeadm control plane (etcd quorum, kube-apiserver), Cilium agent | 2 vCPU, 4 GB RAM, 32 GB disk |
| `worker` → `[workernode]` | kubelet + workload pods, Cilium agent | 2 vCPU, 8 GB RAM, 32 GB disk |

### Default nodes (from `proxmox/variables.tf`)

| Name | VM ID | PVE node | IP | Cloned from | Datastore |
|---|---|---|---|---|---|
| `edge` | 111 | proxmox-04 | 192.168.1.9 | 9500 | local |
| `controlplan-01` | 213 | proxmox-01 | 192.168.1.11 | 9100 | worker |
| `controlplan-02` | 211 | proxmox-02 | 192.168.1.12 | 9400 | local |
| `controlplan-03` | 212 | proxmox-03 | 192.168.1.13 | 9300 | local |
| `workernode-01` | 221 | proxmox-01 | 192.168.1.21 | 9100 | worker |
| `workernode-02` | 223 | proxmox-02 | 192.168.1.22 | 9400 | local |
| `workernode-03` | 222 | proxmox-03 | 192.168.1.23 | 9300 | local |

### Scaling

`cluster_node_specs` is a map of role → **list** of VM specs, one entry = one VM (a map key holds only one value, hence the list). Add or remove entries to scale a role; set `node_name` per entry to spread VMs across PVE hosts. A `validation` block on the variable rejects duplicate VM names, VM IDs, or IP offsets across roles before anything is planned — duplicate names would otherwise be silently dropped by `merge()` in `locals.tf`.

## Architecture Decisions

| # | Decision | Why |
|---|---|---|
| 1 | Vanilla kubeadm | Upstream-standard control plane, no distribution wrapper — what you learn here transfers directly to managed Kubernetes |
| 2 | HA via embedded etcd quorum | No separate database; the first CP initializes, the rest join with `--control-plane` (certificates uploaded by the first CP) |
| 3 | One "super-node" for LB + NFS + S3 | Lab has limited VMs — edge services share one VM to save RAM and disks |
| 4 | Terraform owns VMs, Ansible owns software | Clean split: infrastructure state vs. software state |
| 5 | Per-VM spec entries | Scaling = adding/removing list entries; names, VM IDs, and IPs are explicit per VM |
| 6 | Clone from template VMs | Fast, consistent provisioning; cloud-init only sets hostname, user, SSH keys, and IP |
| 7 | Terraform renders the Ansible inventory + HAProxy config | No drift between topology and config — both come from the same variables |
| 8 | HA API endpoint = HAProxy `:6443` TCP passthrough | kube-apiserver certs carry the LB address (`--control-plane-endpoint`); kubeconfigs/join commands target the LB and survive a CP outage; TLS terminates at the API server, haproxy signs nothing |
| 9 | Cilium as CNI with `ipam.mode=kubernetes` | eBPF datapath + Hubble observability; pod IPs come from the per-node CIDRs kubeadm carved out of `--pod-network-cidr=10.244.0.0/16` — no second IPAM range |
| 10 | containerd 2.x wired to crun | Lean OCI runtime stack, pinned via APT package holds so upgrades stay deliberate |
| 11 | Two storage tiers: NFS + Garage | NFS for shared file state, Garage for S3 objects |
| 12 | Secrets outside git | Terraform reads `secrets.auto.tfvars` (gitignored); Ansible reads env vars |
| 13 | Syslog fan-out through HAProxy | One entry point (`:514` TCP/UDP) balanced across all K8s nodes (`:30514`) |
| 14 | Phased security hardening, UFW off by default | `docs/security-hardening-plan.md`; per-phase toggles in `group_vars/all.yml`, pilot one node before enabling the firewall |
| 15 | CloudFront origin groups, on-premise-first with failover | `/api/*` and static traffic prefer the on-premise ingress (`portfolio-origin.traipoap.com`); the S3 bucket (static) and Lambda (API, when re-enabled) absorb 4xx/5xx — the site survives cluster outages |
| 16 | Lambda/ECR modules kept but disabled | the API runs as Gin on the on-premise ingress; the container path stays one uncomment + `api_origin_mode` switch away |
| 17 | One HCP Terraform workspace per stack | `proxmox` + `aws` workspaces isolate state; every push is versioned and rollback-able in the HCP UI |

## Tech Stack

| Category | Tools |
|---|---|
| Infrastructure | Proxmox VE, Terraform (`bpg/proxmox` 0.125.2, HCP remote state), Ansible |
| Kubernetes | kubeadm v1.38 (embedded etcd quorum), HAProxy-fronted API |
| CNI / observability | Cilium 1.20 (eBPF, VXLAN), Hubble Relay + Hubble UI |
| Container runtimes | containerd 2.x + crun |
| Edge / logging | HAProxy (L7 LB, stats, syslog relay, `:6443` API LB) |
| Storage | nfs-kernel-server, Garage 2.6.0 (S3-compatible) |
| Cloud edge (`aws/`) | AWS CloudFront + S3 + ACM + VPC (`hashicorp/aws` ≥ 6.0), Cloudflare DNS (`cloudflare/cloudflare` ~> 5), HCP workspace `aws` |

## Repository Structure

```text
.
├── ansible/
│   ├── ansible.cfg                        # python3.13, pipelining, roles path
│   ├── inventory/
│   │   ├── hosts                          # rendered by Terraform (hosts.tpl): load_balance, controlplan, workernode
│   │   └── group_vars/                    # all.yml toggles + per-group firewall rules
│   ├── logs/                              # quickstart.sh bootstrap logs (generated)
│   ├── playbooks/
│   │   ├── 00-prerequisites.yml           # common tools (k8s nodes) + HAProxy (super-node)
│   │   ├── 01-k3s-cluster-setup.yml       # LEGACY K3s cluster — never run on the kubeadm nodes
│   │   ├── 02-servicemesh.yml             # LEGACY Istio for the K3s stack
│   │   ├── 03-storage-networking.yml      # NFS server on the super-node
│   │   ├── 04-garage-deploy.yml           # Garage 2.6 S3 on the super-node
│   │   ├── 05-gitops-bootstrap.yml        # LEGACY FluxCD for the K3s stack
│   │   ├── 06-security-hardening.yml      # SSH/unattended-upgrades/fail2ban/UFW — phased
│   │   ├── 07-k8s-cluster-setup.yml       # kubeadm HA cluster (LB endpoint, CP join, workers)
│   │   ├── 08-shutdown-vms.yml            # graceful guest-OS VM shutdown (migration utility)
│   │   ├── 09-cilium-cni.yml              # Cilium CNI + Hubble UI (documented default install)
│   │   └── quickstart.sh                  # runs 00 → 07 → 09 → 03 → 04 → 06 in order
│   └── roles/
│       ├── common/                        # base packages, qemu-guest-agent
│       ├── fluxcd/                        # LEGACY (K3s GitOps flow)
│       ├── garage/                        # Garage binary, config, systemd unit
│       ├── istio/                         # LEGACY (K3s service mesh)
│       ├── k3s-agent/                     # LEGACY (K3s worker join)
│       ├── k3s-server/                    # LEGACY (K3s server init/join)
│       ├── k8s-cluster-setup/             # containerd 2.x + crun, kubeadm packages + holds
│       ├── load-balance/                  # HAProxy install + config (incl. :6443 API backend)
│       ├── nfs/                           # disk prep, exports, nfs-kernel-server
│       ├── runtime/                       # LEGACY (youki/crun runtime for the K3s stack)
│       └── security-hardening/            # phased hardening per docs/security-hardening-plan.md
├── aws/
│   ├── README.md                          # edge architecture diagram
│   ├── environments/dev/                  # the AWS edge — HCP workspace "aws" (see below)
│   │   ├── backend.tf                     # HCP Terraform backend + required providers
│   │   ├── main.tf                        # wires vpc, iam, acm, s3, cloudfront (ecr/lambda disabled)
│   │   ├── provider.tf                    # aws + cloudflare providers
│   │   ├── variables.tf                   # every knob for the edge stack
│   │   └── secrets.auto.tfvars            # gitignored — AWS keys, Cloudflare token, env config
│   └── modules/                           # vpc, iam, s3, ecr, acm, cloudfront, lambda
├── azure/
│   └── environments/dev/                  # scaffolding — azurerm example (resource group + VNet)
├── docs/
│   └── security-hardening-plan.md         # phase plan + rollback notes for playbook 06
├── gcp/
│   └── environments/dev/                  # scaffolding — google provider, no resources yet
├── proxmox/                               # the Proxmox VM stack (formerly terraform/)
│   ├── backend.tf                         # HCP Terraform (org: traipoap, workspace: proxmox) + providers
│   ├── provider.tf                        # bpg/proxmox (SSH agent mode)
│   ├── variables.tf                       # networking + per-role VM spec lists
│   ├── locals.tf                          # flattens specs into the node map
│   ├── main.tf                            # clone VMs, cloud-init, wait for SSH, render files
│   ├── secrets.auto.tfvars                # gitignored — password + SSH keys
│   └── templates/
│       ├── hosts.tpl                      # → ansible/inventory/hosts
│       └── haproxy.tpl                    # → ansible/roles/load-balance/templates/haproxy.cfg.j2
└── README.md
```

Playbook numbers are not contiguous — they follow the order the playbooks were introduced. The quickstart run order is `00 → 07 → 09 → 03 → 04 → 06` (see Quickstart). Playbooks `01`/`02`/`05` belong to the legacy K3s stack (kept for reference — never run them against the kubeadm nodes), and `08` is a one-off migration utility (graceful VM shutdown).

## Quickstart

### Prerequisites

- A Proxmox VE host with:
  - Template VMs for cloning: **9100, 9300, 9400, 9500** — or adjust `clone_vm_id` per entry in `cluster_node_specs`
  - A bridge (default `vmbr0`) on the cluster subnet (default `192.168.1.0/24`, gateway `192.168.1.1`)
  - Datastores used in the default specs: `local`, `worker`
- A Proxmox user with API access
- Terraform CLI and an HCP Terraform account (org `traipoap`, workspace `proxmox`) — or switch `backend.tf` to a local backend
- Ansible on the control machine, with key-based SSH to the VMs (cloud-init injects your keys)

### 1. Clone the repository

```bash
git clone <this-repo> && cd infra
```

### 2. Configure Terraform

Create `proxmox/secrets.auto.tfvars` (gitignored):

```hcl
proxmox_password = "CHANGE_ME"
ssh_public_keys  = ["ssh-ed25519 AAAA... you@example.com"]
```

Everything else has defaults in `variables.tf` — override via `terraform.tfvars` or `-var` as needed:

| Variable | Default | Purpose |
|---|---|---|
| `proxmox_endpoint` | `https://proxmox.example.com` | Proxmox API endpoint |
| `proxmox_username` / `proxmox_ssh_username` | `example@pam` / `example` | API and SSH usernames |
| `ssh_username` | `example` | User created on every VM via cloud-init |
| `network_bridge` / `cluster_subnet` / `gateway_ip` | `vmbr0` / `192.168.1.0/24` / `192.168.1.1` | VM networking |
| `cluster_node_specs` | see `variables.tf` | Per-VM list per role: name, VM ID, PVE node, CPU, RAM, IP, disks, clone source |
| `timezone` | `Asia/Bangkok` | Set on every VM |

### 3. Provision the VMs

```bash
cd proxmox
terraform login
terraform apply
```

Terraform:

1. Generates per-VM cloud-init snippets (hostname, user, SSH keys, static IP)
2. Clones and configures the VMs (CPU, RAM, disks, bridge), then **waits for every node to become SSH-ready** (fails with a clear error after ~5 minutes if a node never comes up)
3. Renders `../ansible/inventory/hosts` and the HAProxy config from the same node list

> ⚠️ `node_name` is a ForceNew attribute of the Proxmox VM resource — changing it for an existing entry **destroys and re-clones that VM** on the new PVE node (same VM ID). Keep names/VM IDs stable per VM; add or remove entries to scale.

### 4. Run the Ansible playbooks

```bash
cd ../ansible
# optional — auto-generated with secure defaults if unset (consumed by 04-garage-deploy):
export RPC_SECRET="$(openssl rand -hex 32)"
export ADMIN_TOKEN="$(openssl rand -A 64)"
export GARAGE_DEFAULT_ACCESS_KEY="GK$(openssl rand -hex 16)"
export GARAGE_DEFAULT_SECRET_KEY="$(openssl rand -hex 32)"

./playbooks/quickstart.sh
```

`quickstart.sh` runs the playbooks in order (15 s pause between them), stops on first failure, and tees to `ansible/logs/bootstrap-<timestamp>.log`:

| Playbook | What it does |
|---|---|
| `00-prerequisites` | Common role on all k8s nodes + HAProxy (load-balance role) on the super-node |
| `07-k8s-cluster-setup` | The kubeadm HA cluster — phase table under [Kubernetes Cluster](#kubernetes-cluster-kubeadm) |
| `09-cilium-cni` | Cilium CNI (`ipam.mode=kubernetes`) + Hubble with UI; nodes flip to Ready |
| `03-storage-networking` | Prepares `nfs_disk_device` if set (partition + ext4 + mount), otherwise a plain directory on the root FS; exports `/nfs`; runs nfs-kernel-server |
| `04-garage-deploy` | Garage 2.6.0 (single-node) with a hardened systemd unit; APIs bind to the node IPv4; data on `/s3/data` |
| `06-security-hardening` | Phased hardening (SSH, unattended upgrades, fail2ban; UFW **off by default**) — `docs/security-hardening-plan.md` |

Any playbook can also be run individually:

```bash
ansible-playbook -i inventory/hosts playbooks/09-cilium-cni.yml
```

### 5. Verify

```bash
ssh <user>@192.168.1.11
sudo kubectl --kubeconfig /etc/kubernetes/admin.conf get nodes -o wide  # all 6 Ready
sudo env KUBECONFIG=/etc/kubernetes/admin.conf cilium status            # Cilium/Operator/Envoy OK
curl -s http://<super-node>:8080     # HAProxy stats (admin:securepass) — kubernetes_api m1/m2/m3 UP
mc alias set garage http://<super-node>:3900 \
  $GARAGE_DEFAULT_ACCESS_KEY $GARAGE_DEFAULT_SECRET_KEY
```

### Environment variables consumed by Ansible

| Variable | Required | If unset |
|---|---|---|
| `RPC_SECRET` | No | auto-generated (64 hex) |
| `ADMIN_TOKEN` | No | auto-generated (64 alphanumeric) |
| `GARAGE_DEFAULT_ACCESS_KEY` | No | auto-generated (`GK` + 32 hex) |
| `GARAGE_DEFAULT_SECRET_KEY` | No | auto-generated (64 hex) |

## Kubernetes Cluster (kubeadm)

The cluster: **3 control planes + 3 workers** (`192.168.1.11–.13` / `.21–.23`), Debian 13, Kubernetes **v1.38.0**, containerd 2.4.3 + crun. The API is reached through the HAProxy LB on the super-node: `https://192.168.1.9:6443` (TCP passthrough, round-robin over all three CPs — losing one CP does not break kubeconfigs or joins).

### Phases — `07-k8s-cluster-setup.yml`

| Phase | What it does |
|---|---|
| 1+2 | Every node: cgroup v2 check, swap off, kernel modules, sysctls, containerd 2.x wired to crun, kubelet/kubeadm/kubectl from pkgs.k8s.io (v1.38) + package holds |
| 3 | `kubeadm init` on the **first** CP with `--control-plane-endpoint=<LB>:6443` and `--pod-network-cidr=10.244.0.0/16`; re-runs refuse to continue if the endpoint recorded in `kube-public/cluster-info` differs (TLS discovery would break — `kubeadm reset -f` first) |
| 3b | Upload CP certificates (`upload-certs`) and join the remaining CPs with `--control-plane --certificate-key` → real etcd/apiserver quorum behind the LB |
| 4 | Join the workers (the join command carries the LB endpoint + `--cri-socket`) |

`09-cilium-cni.yml` (idempotent): installs cilium-cli (checksum-verified) on the first CP, runs `cilium install --set ipam.mode=kubernetes` — pod IPs come from the per-node CIDRs kubeadm carved out of `10.244.0.0/16` — then `cilium status --wait`, a node-Ready wait, and `cilium hubble enable --ui`. kube-proxy stays in place (no replacement). Tunables: `-e cilium_version=X.Y.Z` (default: cilium-cli auto-detects the compatible release), `-e hubble_enabled=false`.

### Verify & use

```bash
ssh traipoap@192.168.1.11
sudo kubectl --kubeconfig /etc/kubernetes/admin.conf get nodes -o wide    # all 6 Ready
sudo env KUBECONFIG=/etc/kubernetes/admin.conf cilium status              # Cilium/Operator/Envoy OK
```

The cluster kubeconfig lives in `/etc/kubernetes/admin.conf` on the CPs (playbook 07 also copies it to the admin user's `~/.kube/config` there). From your own machine, copy it into a dedicated context rather than overwriting `~/.kube/config` blindly.

Hubble UI (the `hubble-ui` Service is ClusterIP): tunnel from your machine and open `http://localhost:12000`:

```bash
ssh -L 12000:<hubble-ui ClusterIP>:80 traipoap@192.168.1.11   # find the IP: kubectl get svc -n kube-system hubble-ui
# or on a CP: sudo env KUBECONFIG=/etc/kubernetes/admin.conf cilium hubble ui
```

### Companion playbooks

- `06-security-hardening.yml` — phased hardening (SSH drop-in, unattended upgrades, fail2ban, UFW **off by default**, optional sysctl); toggles in `inventory/group_vars/all.yml`, per-group firewall rules in `group_vars/controlplan.yml` / `workernode.yml` (they already allow the Cilium VXLAN overlay `8472/udp` and keep `FORWARD` ACCEPT). Plan + rollback: `docs/security-hardening-plan.md`.

## Storage

### NFS (super-node)

Driven by the `nfs` role variables (`roles/nfs/defaults/main.yml`):

- `nfs_disk_device` empty (default) → NFS exports a plain directory on the root filesystem
- Set it to a whole spare disk (+ `nfs_create_partition: true`) or a free partition (+ `false`) → the role partitions, formats ext4, and mounts it at `/nfs`
- Refuses to touch a device that is already mounted — never point it at the system root
- Export: `/nfs *(rw,sync,no_subtree_check,all_squash,anonuid=0,anongid=0)`

Intended for shared file state.

### Garage (super-node, S3-compatible)

Single-node Garage 2.6.0 under a hardened systemd unit (`ProtectSystem=strict`, `NoNewPrivileges`, private tmp):

| Endpoint | Bind | Purpose |
|---|---|---|
| S3 API | node IPv4 `:3900` | region `garage`, root domain `*.s3.garage.localhost` |
| Web | node IPv4 `:3902` | root domain `*.web.garage.localhost` |
| Admin | node IPv4 `:3903` | token-protected — restrict via firewall |

- Data: `/s3/data`, metadata: `/s3/meta`
- `default-bucket` created at first start from the Garage keys
- Config in `/etc/garage.toml`; credentials in the systemd unit environment

## Load Balancing & Logging (super-node)

HAProxy (config rendered by Terraform from `templates/haproxy.tpl`):

- **`:80`** — L7 HTTP across worker nodes, `balance source` with `JSESSIONID` cookie stickiness
- **`:6443`** — kubeadm API LB: TCP passthrough (`mode tcp`, `ssl-hello-chk`) round-robin over all three control planes; TLS terminates at the API server (the LB address is in the kube-apiserver cert SANs via `--control-plane-endpoint`)
- **`:8080`** — stats page (`stats auth admin:securepass`) — shows the `kubernetes_api` backend health (m1/m2/m3)
- **`:514` TCP + UDP** — syslog relay fan-out to every K8s node on `:30514`

## Service Ports

| Service | Node(s) | Port(s) |
|---|---|---|
| Kubernetes API (kubeadm, via LB) | super-node → controlplan | 6443 |
| etcd peer | controlplan | 2379–2380 |
| kubelet API | all K8s nodes | 10250 |
| Cilium VXLAN overlay | all K8s nodes | 8472/udp |
| Hubble UI + Relay (in-cluster Services) | cluster-wide (ClusterIP) | 80 — tunnel or `cilium hubble ui` to reach |
| HAProxy L7 LB / stats | super-node | 80 / 8080 |
| Syslog relay (in) / receivers (out) | super-node / all K8s nodes | 514 → 30514 |
| NFS | super-node | 2049 |
| Garage S3 / Web / Admin | super-node | 3900 / 3902 / 3903 (node IP) |

## Security

- Secrets never land in git: `secrets.auto.tfvars` is gitignored, Ansible reads env vars
- `06-security-hardening.yml` (plan: `docs/security-hardening-plan.md`): SSH hardening drop-in, unattended security upgrades, fail2ban (control node / lab / Tailscale peers in `ignoreip`), optional sysctl phase — **UFW is off by default**; enable via the toggles in `group_vars/all.yml` and pilot one node first. Per-group inbound rules (API 6443, etcd 2379–2380 on CPs, kubelet 10250, CNI VXLAN 8472/udp) live in `group_vars/controlplan.yml` / `workernode.yml`; `FORWARD` stays ACCEPT so the pod overlay works
- Garage systemd unit sandboxed; admin API on the node IP — restrict it with the firewall
- TLS 1.2+ enforced on HAProxy

> Lab platform. For production: move `admin:securepass` out of the templates, restrict the NFS export to the cluster subnet, terminate TLS at the edge.

## AWS Edge (CloudFront + S3 + on-premise origin)

`aws/environments/dev` is the public edge in front of the lab: a CloudFront distribution serving **portfolio.traipoap.com** (Cloudflare keeps the CNAME to the distribution, DNS-only/grey cloud), with the on-premise ingress as the primary origin and the S3 static site as failover. The ACM certificate is DNS-validated through CNAME records the `acm` module writes to Cloudflare automatically.

```mermaid
flowchart LR
  usr([Browser]) --> cf["CloudFront<br/>portfolio.traipoap.com"]
  cf -->|"/api/*"| onprem["on-premise ingress<br/>portfolio-origin.traipoap.com<br/>(Astro/nginx + Gin, Cloudflare Tunnel)"]
  cf -->|"static: origin group"| grp{{"OnPrem-S3-OriginGroup"}}
  grp -->|"1st"| onprem
  grp -->|"5xx failover"| s3["S3 astro-static-app-dev-2026<br/>(OAC s3-astro-oac)"]
```

### What's deployed (dev)

| Piece | Value |
|---|---|
| CloudFront distribution | alias `portfolio.traipoap.com`, viewer cert = ACM `portfolio.traipoap.com` (us-east-1), CloudFront function `astro-static-app-dev-2026-astro-router` (clean-URL rewrite) |
| Origins | on-premise ingress `portfolio-origin.traipoap.com` (primary — `/api/*` + static) · S3 `astro-static-app-dev-2026` (ap-southeast-7, behind OAC) as static failover |
| API routing | `api_origin_mode` = `on-premise` by default (`/api/*` → OnPrem-Origin only); `lambda` / `group` switch to the Function URL or on-premise-first-with-Lambda-failover |
| TLS | ACM cert `portfolio.traipoap.com` (ISSUED), validation CNAMEs managed in Cloudflare by Terraform |
| Network | VPC `microservices` (172.16.0.0/16) + 3 × /26 subnets — `172.16.0.0/26`, `.64/26`, `.128/26` → AZ ap-southeast-7a/b/c (`.192/26` spare), IGW, public route table |
| IAM | role `portfolio-lambda-role` + inline policy — execution role for the Lambda modules |

**`ecr` and `lambda` are currently disabled** (commented out in `main.tf`): the API runs as Gin on the on-premise ingress. Re-enabling is one uncomment away — switch `api_proxy_target` back to the Lambda Function URL (the comment in `main.tf` shows the line) and set `api_origin_mode` as needed.

### Deploying

```bash
cd aws/environments/dev
terraform init    # links to HCP workspace "aws" (backend.tf)
terraform plan
terraform apply
```

All knobs + secrets live in `secrets.auto.tfvars` (gitignored): AWS keys, Cloudflare API token + zone ID, VPC/S3/CloudFront names, and the `portfolio.*` domains.

### Recovering after state loss

If the state is lost, the resources are re-adopted with **import blocks** (Terraform ≥ 1.7) in a temporary `imports.tf` — this is exactly how the dev state was rebuilt on 2026-12-24:

1. Collect the real resource IDs (AWS CLI/console: VPC, subnets, IGW, route table + associations, SG, NACL, IAM role, ACM cert ARN, S3 bucket, CloudFront distribution/OAC/function; Cloudflare: `zone_id/record_id` per DNS record).
2. One `import { to = module.<module>.<resource>  id = "<id>" }` per resource — and make sure `secrets.auto.tfvars` still matches what was originally applied, because name-derived values (IAM role name, CloudFront function name, ACM domain) are ForceNew: a mismatch shows up as destroys + replaces instead of a clean import.
3. `terraform plan` must read `N to import, 0 to destroy`, then `terraform apply`, then **delete `imports.tf`** (import blocks are one-shot — keeping them errors on the next run).

Gotchas hit while doing this: `aws_acm_certificate_validation` and `null_resource` do **not** support import (they are simply recreated on apply — harmless); route table associations import as `subnet_id/route_table_id`; Cloudflare DNS records import as `zone_id/record_id`.

## Terraform State

State is stored remotely on **HCP Terraform** (organization `traipoap`) — one workspace per stack:

| Stack | Directory | HCP workspace | Backend file |
|---|---|---|---|
| Proxmox VMs | `proxmox/` | `proxmox` | `proxmox/backend.tf` |
| AWS edge | `aws/environments/dev/` | `aws` | `aws/environments/dev/backend.tf` |

The workspaces run in **local execution mode**: `terraform plan/apply` execute on your machine and push a new state version to HCP afterwards — every push is kept as a version you can browse and roll back to in the HCP UI (workspace → States tab).

```bash
cd proxmox                      # or cd aws/environments/dev
terraform init                  # links this directory to the HCP workspace
terraform state list            # lists resources in the remote state
terraform show                  # dumps the full remote state
```

- Never run Terraform from a different directory or workspace — that is a different state.
- The HCP workspace holds the real state; local `*.tfstate` files are gitignored. In `aws/environments/dev` the local `terraform.tfstate` is a 0-byte remnant of the migration to HCP — `terraform.tfstate.backup` keeps the last local snapshot (22 resources) for reference.
- Lost the AWS state? See [Recovering after state loss](#recovering-after-state-loss).

## Destroying the Cluster

```bash
cd proxmox
terraform destroy
```

Removes the cloned VMs and cloud-init snippets. Template VMs and local files are left in place.

The AWS edge is a separate stack with its own state: `cd aws/environments/dev && terraform destroy` tears down CloudFront/S3/ACM/VPC/IAM. Note the S3 bucket is `force_destroy = false` — empty it first or the destroy fails.

## Troubleshooting

- **`wait_for_ssh` fails after ~5 minutes** — a VM never became SSH-reachable. Check the VM's serial console, `ssh_public_keys` in `secrets.auto.tfvars`, and the template VM's cloud-init support.
- **A VM got recreated when you changed `node_name`** — expected: `node_name` is ForceNew, so Terraform destroys and re-clones the VM on the new PVE node. Keep names/VM IDs stable; scale by adding/removing entries instead.
- **Worker won't join (playbook 07, phase 4)** — verify reachability to the LB / first CP on `:6443`; mint a fresh join command with `kubeadm token create --print-join-command --kubeconfig /etc/kubernetes/admin.conf` (tokens expire); the node's CRI socket must match `--cri-socket`.
- **All nodes `NotReady` after playbook 07** — expected until a CNI is applied: run `09-cilium-cni.yml` (its `ipam.mode=kubernetes` allocates from the per-node CIDRs of `--pod-network-cidr=10.244.0.0/16`, so the ranges always match).
- **`x509: certificate signed by unknown authority` during a kubeadm join/token** — usually a stale `~/.kube/config` from an earlier `kubeadm init` (the CA changed after a reset/re-init). Always pass `--kubeconfig /etc/kubernetes/admin.conf` explicitly (the playbooks do).
- **Playbook 07 re-run refuses to continue** — the endpoint recorded in `kube-public/cluster-info` differs from the configured LB endpoint. Run `kubeadm reset -f` on the node (and any joined worker), then re-run.
- **`kubectl` not working locally** — the cluster kubeconfig is `/etc/kubernetes/admin.conf` on the control planes (playbook 07 copies it to the admin user's `~/.kube/config` there); copy it to your machine into a dedicated context, or work over SSH.
- **Hubble UI unreachable** — the `hubble-ui` Service is ClusterIP; use the SSH tunnel from the Kubeadm section or `cilium hubble ui` on a control plane.
- **Garage credentials** — if auto-generated, the full values are in `/etc/garage.toml` and the systemd unit on the super-node.
- **HAProxy shows no backends** — confirm `inventory/hosts` and `haproxy.cfg.j2` were rendered by the latest `terraform apply` (both are generated files).
- **Ansible logs** — `ansible/logs/bootstrap-<timestamp>.log`
- **AWS dev state lost / resources showing as unmanaged** — rebuild with import blocks in a temporary `imports.tf` (see [AWS Edge → Recovering after state loss](#aws-edge-cloudfront--s3--on-premise-origin)), then delete the file after a successful apply.
