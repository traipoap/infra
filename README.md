# Infra — Kubernetes Platform on Proxmox

![Kubernetes](https://img.shields.io/badge/Kubernetes-kubeadm%20v1.38-326ce5)
![CNI](https://img.shields.io/badge/CNI-Cilium%201.20-2453ff)
![GitOps](https://img.shields.io/badge/GitOps-FluxCD-5468ff)
![IaC](https://img.shields.io/badge/IaC-Terraform%20%7C%20Ansible-7b42bc)
![Storage](https://img.shields.io/badge/Storage-NFS%20%7C%20Garage-3269a1)

A Kubernetes lab platform on Proxmox with **two Ansible-managed stacks**:

- **Current — vanilla kubeadm cluster** (playbooks 06–09): 3 control-plane + 3 worker VMs on Debian 13, Kubernetes v1.38, HA API through an HAProxy LB endpoint (`:6443` TCP passthrough to every control plane), containerd 2.x + crun, Cilium CNI (eBPF, `ipam.mode=kubernetes`) with Hubble observability + UI, and phased security hardening.
- **Legacy — K3s stack** (playbooks 00–05, being decommissioned): K3s (embedded etcd), Istio (ambient) + Gateway API, FluxCD GitOps, NFS + Garage (S3) storage. Kept runnable for reference — do NOT point the legacy plays at the kubeadm nodes.

Terraform clones VMs from template VMs and renders the Ansible inventory and HAProxy config; Ansible owns all software state. `terraform apply` builds the platform, `terraform destroy` tears it down.

## Architecture

```mermaid
flowchart TD
  TF["Terraform<br/>(bpg/proxmox + HCP state)"] -->|clone template VMs, cloud-init| SN["super-node<br/>HAProxy (:6443 API LB · :80 · :514) · NFS · Garage"]
  TF -->|clone template VMs, cloud-init| M1["controlplan-N<br/>kubeadm control plane · etcd · Cilium"]
  TF -->|clone template VMs, cloud-init| W1["workernode-N<br/>kubelet · workloads · Cilium agent"]
  TF -->|render inventory + HAProxy cfg| ANS["Ansible"]
  ANS --> SN
  ANS --> M1
  ANS --> W1
  M1 -.->|"legacy K3s stack"| GIT["GitHub repo<br/>(clusters/staging)"]
  GIT -.->|"GitOps sync (legacy)"| M1
  CLI["Clients / log emitters"] -->|":80 L7 · :514 syslog"| SN
  SN -->|S3 :3900 · NFS /nfs| W1
```

### Node roles

| Role (terraform → inventory group) | Runs | Default spec |
|---|---|---|
| `super` → `[load_balance]` | HAProxy (L7 LB, syslog relay, **kubeadm API LB `:6443`**), NFS server, Garage (S3) | 2 vCPU, 4 GB RAM, 32 GB disk |
| `master` → `[controlplan]` | kubeadm control plane (etcd quorum, kube-apiserver), Cilium agent | 2 vCPU, 4 GB RAM, 32 GB disk |
| `worker` → `[workernode]` | kubelet + workload pods, Cilium agent | 2 vCPU, 8 GB RAM, 32 GB disk |

### Default nodes (from `terraform/variables.tf`)

| Name | VM ID | PVE node | IP | Cloned from |
|---|---|---|---|---|
| `edge` | 111 | proxmox-04 | 192.168.1.9 | 9500 |
| `controlplan-01` | 211 | proxmox-02 | 192.168.1.11 | 9400 |
| `controlplan-02` | 212 | proxmox | 192.168.1.12 | 9300 |
| `controlplan-03` | 213 | proxmox-01 | 192.168.1.13 | 9100 |
| `workernode-01` | 221 | proxmox-01 | 192.168.1.21 | 9100 |
| `workernode-02` | 222 | proxmox | 192.168.1.22 | 9300 |
| `workernode-03` | 223 | proxmox-02 | 192.168.1.23 | 9400 |

### Scaling

`cluster_node_specs` is a map of role → **list** of VM specs, one entry = one VM (a map key holds only one value, hence the list). Add or remove entries to scale a role; set `node_name` per entry to spread VMs across PVE hosts. A `validation` block on the variable rejects duplicate VM names, VM IDs, or IP offsets across roles before anything is planned — duplicate names would otherwise be silently dropped by `merge()` in `locals.tf`.

## Architecture Decisions

| # | Decision | Why |
|---|---|---|
| 1 | Vanilla kubeadm for the main cluster (K3s = legacy) | Upstream-standard control plane on dedicated VMs; the K3s stack is kept for reference only and is being decommissioned |
| 2 | HA via embedded etcd quorum | No separate database; the first CP initializes, the rest join with `--control-plane` (certificates uploaded by the first CP) |
| 3 | One "super-node" for LB + NFS + S3 | Lab has limited VMs — edge services share one VM to save RAM and disks |
| 4 | Terraform owns VMs, Ansible owns software | Clean split: infrastructure state vs. software state |
| 5 | Per-VM spec entries | Scaling = adding/removing list entries; names, VM IDs, and IPs are explicit per VM |
| 6 | Clone from template VMs | Fast, consistent provisioning; cloud-init only sets hostname, user, SSH keys, and IP |
| 7 | Terraform renders the Ansible inventory + HAProxy config | No drift between topology and config — both come from the same variables |
| 8 | Disable Traefik and K3s local storage | Ingress via Gateway API/Istio, storage via NFS/Garage — no redundant components |
| 9 | crun default + youki `RuntimeClass` | Try alternative OCI runtimes via plain `runtimeClassName` |
| 10 | Istio ambient + Gateway API | Lightweight mesh with mTLS and a standards-based ingress API, no sidecars everywhere |
| 11 | Two storage tiers: NFS + Garage | NFS for shared file state, Garage for S3 objects |
| 12 | GitOps with FluxCD | `flux bootstrap github` binds the cluster to a repo; extra controllers enable automatic image updates |
| 13 | Secrets outside git | Terraform reads `secrets.auto.tfvars` (gitignored); Ansible reads env vars |
| 14 | Syslog fan-out through HAProxy | One entry point (`:514` TCP/UDP) balanced across all K8s nodes (`:30514`) |
| 15 | HA API endpoint = HAProxy `:6443` TCP passthrough | kube-apiserver certs carry the LB address (`--control-plane-endpoint`); kubeconfigs/join commands target the LB and survive a CP outage; TLS terminates at the API server, haproxy signs nothing |
| 16 | Cilium as CNI with `ipam.mode=kubernetes` | eBPF datapath + Hubble observability; pod IPs come from the per-node CIDRs kubeadm carved out of `--pod-network-cidr=10.244.0.0/16` — no second IPAM range |
| 17 | Phased security hardening, UFW off by default | `docs/security-hardening-plan.md`; per-phase toggles in `group_vars/all.yml`, pilot one node before enabling the firewall |

## Tech Stack

| Category | Tools |
|---|---|
| Infrastructure | Proxmox VE, Terraform (`bpg/proxmox` 0.111.1, HCP remote state), Ansible |
| Kubernetes | kubeadm v1.38 (current), K3s (legacy), Istio 1.30 ambient + Gateway API v1.6 (legacy) |
| CNI / observability | Cilium 1.20 (eBPF, VXLAN), Hubble Relay + Hubble UI |
| Container runtimes | containerd 2.x + crun (kubeadm); youki 0.7 `RuntimeClass` (legacy K3s) |
| Edge / logging | HAProxy (L7 LB, stats, syslog relay, `:6443` API LB) |
| Storage | nfs-kernel-server, Garage 2.6.0 (S3-compatible) |
| GitOps | FluxCD (bootstrapped from GitHub) |

## Repository Structure

```text
.
├── ansible/
│   ├── ansible.cfg                        # python3.13, pipelining, roles path
│   ├── inventory/hosts                    # rendered by Terraform (hosts.tpl): load_balance, controlplan, workernode
│   ├── logs/                              # quickstart.sh bootstrap logs
│   ├── playbooks/
│   │   ├── 00-prerequisites.yml           # common tools (k8s nodes) + HAProxy (super-node)
│   │   ├── 01-k3s-cluster-setup.yml       # LEGACY K3s: init/join masters+workers, kubeconfig fetch
│   │   ├── 02-servicemesh.yml             # LEGACY: Istio ambient + Gateway API
│   │   ├── 03-storage-networking.yml      # NFS server on the super-node
│   │   ├── 04-garage-deploy.yml           # Garage 2.6 S3 on the super-node
│   │   ├── 05-gitops-bootstrap.yml        # LEGACY: FluxCD bootstrap from GitHub
│   │   ├── 06-security-hardening.yml      # SSH/unattended-upgrades/fail2ban/UFW — phased
│   │   ├── 07-k8s-cluster-setup.yml       # kubeadm HA cluster (LB endpoint, CP join, workers)
│   │   ├── 08-shutdown-vms.yml            # graceful guest-OS shutdown (migration helper)
│   │   ├── 09-cilium-cni.yml              # Cilium CNI + Hubble UI (documented default install)
│   │   ├── quickstart.sh                  # runs the LEGACY K3s flow 00–05 in order
│   │   └── files/                         # fetched kubeconfig (gitignored)
│   └── roles/
│       ├── common/                        # base packages, qemu-guest-agent
│       ├── fluxcd/                        # Flux CLI + GitHub bootstrap (legacy)
│       ├── garage/                        # Garage binary, config, systemd unit
│       ├── istio/                         # istioctl, ambient profile, Gateway API (legacy)
│       ├── k3s-agent/                     # legacy: join K3s workers
│       ├── k3s-server/                    # legacy: initialize / join K3s masters
│       ├── k8s-cluster-setup/             # containerd 2.x + crun, kubeadm packages + holds
│       ├── load-balance/                  # HAProxy install + config (incl. :6443 API backend)
│       ├── nfs/                           # disk prep, exports, nfs-kernel-server
│       ├── runtime/                       # youki + crun + containerd config (legacy K3s)
│       └── security-hardening/            # phased hardening per docs/security-hardening-plan.md
├── docs/
│   └── security-hardening-plan.md         # phase plan + rollback notes for playbook 06
├── terraform/
│   ├── backend.tf                         # HCP Terraform (org: traipoap, workspace: proxmox)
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

## Quickstart

### Prerequisites

- A Proxmox VE host with:
  - Template VMs for cloning: **9100, 9300, 9400, 9500** — or adjust `clone_vm_id` per entry in `cluster_node_specs`
  - A bridge (default `vmbr0`) on the cluster subnet (default `192.168.1.0/24`, gateway `192.168.1.1`)
  - Datastores used in the default specs: `local`, `worker`
- A Proxmox user with API access
- Terraform CLI and an HCP Terraform account (org `traipoap`, workspace `proxmox`) — or switch `backend.tf` to a local backend
- Ansible on the control machine, with key-based SSH to the VMs (cloud-init injects your keys)
- A GitHub repository for Flux (default: `traipoap/gitops`) and a PAT with **read/write contents** (`--read-write-key`)

### 1. Clone the repository

```bash
git clone <this-repo> && cd infra
```

### 2. Configure Terraform

Create `terraform/secrets.auto.tfvars` (gitignored):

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
cd terraform
terraform login
terraform apply
```

Terraform:

1. Generates per-VM cloud-init snippets (hostname, user, SSH keys, static IP)
2. Clones and configures the VMs (CPU, RAM, disks, bridge), then **waits for every node to become SSH-ready** (fails with a clear error after ~5 minutes if a node never comes up)
3. Renders `../ansible/inventory/hosts` and the HAProxy config from the same node list

> ⚠️ `node_name` is a ForceNew attribute of the Proxmox VM resource — changing it for an existing entry **destroys and re-clones that VM** on the new PVE node (same VM ID). Keep names/VM IDs stable per VM; add or remove entries to scale.

### 4. Run the Ansible playbooks

> ⚠️ `quickstart.sh` builds the **legacy K3s stack** (00–05) for reference. The **current kubeadm cluster** is built by playbooks 07 + 09 — see [Kubeadm cluster (current stack)](#kubeadm-cluster-current-stack) below.

```bash
cd ../ansible
export APP_GIT_SECRET="ghp_..."        # required for 05-gitops-bootstrap
# optional — auto-generated with secure defaults if unset:
export RPC_SECRET="$(openssl rand -hex 32)"
export ADMIN_TOKEN="$(openssl rand -A 64)"
export GARAGE_DEFAULT_ACCESS_KEY="GK$(openssl rand -hex 16)"
export GARAGE_DEFAULT_SECRET_KEY="$(openssl rand -hex 32)"

./playbooks/quickstart.sh
```

`quickstart.sh` runs the playbooks in order (15 s pause between them), stops on first failure, and tees to `ansible/logs/bootstrap-<timestamp>.log`:

| Playbook | What it does |
|---|---|
| `00-prerequisites` | Common role on all k8s nodes + HAProxy (load-balance role) on the super-node; the old IPv6-disable tasks are commented out |
| `01-k3s-cluster-setup` | LEGACY K3s: init on the first master (`--cluster-init`, traefik/local-storage disabled), serial join of extra masters (explicit `k3s_node_ip` identity, full `--tls-san` list) and workers; youki + crun runtimes; fetches the kubeconfig and rewrites the server to the LB IP |
| `02-servicemesh` | LEGACY: Istio (ambient profile, CNI dirs tuned for K3s) + Gateway API CRDs |
| `03-storage-networking` | Prepares `nfs_disk_device` if set (partition + ext4 + mount), otherwise uses a plain directory on the root FS; exports `/nfs`; runs nfs-kernel-server |
| `04-garage-deploy` | Garage 2.6.0 (single-node) with a hardened systemd unit; APIs bind to the node IPv4; data on `/nfs/data` |
| `05-gitops-bootstrap` | LEGACY: Flux CLI + `flux bootstrap github` (owner `traipoap`, repo `gitops`, branch `main`, path `./clusters/staging`, `--read-write-key --personal`, plus image-reflector/image-automation/source-watcher) |

Any playbook can also be run individually:

```bash
ansible-playbook -i inventory/hosts playbooks/02-servicemesh.yml
```

### 5. Verify

```bash
kubectl get nodes -o wide            # controlplane + workers Ready
kubectl get runtimeclass             # "youki" present
curl -s http://<super-node>:8080     # HAProxy stats (admin:securepass)
mc alias set garage http://<super-node>:3900 \
  $GARAGE_DEFAULT_ACCESS_KEY $GARAGE_DEFAULT_SECRET_KEY
ssh <user>@<master> 'flux get sources -A'   # Flux watching the repo
```

### Environment variables consumed by Ansible

| Variable | Required | If unset |
|---|---|---|
| `APP_GIT_SECRET` | Yes (playbook 05) | — |
| `RPC_SECRET` | No | auto-generated (64 hex) |
| `ADMIN_TOKEN` | No | auto-generated (64 alphanumeric) |
| `GARAGE_DEFAULT_ACCESS_KEY` | No | auto-generated (`GK` + 32 hex) |
| `GARAGE_DEFAULT_SECRET_KEY` | No | auto-generated (64 hex) |

## Kubeadm Cluster (current stack)

The live cluster: **3 control planes + 3 workers** (`192.168.1.11–.13` / `.21–.23`), Debian 13, Kubernetes **v1.38.0**, containerd 2.4.3 + crun. The API is reached through the HAProxy LB on the super-node: `https://192.168.1.9:6443` (TCP passthrough, round-robin over all three CPs — losing one CP does not break kubeconfigs or joins).

### Build order

```bash
cd ansible
ansible-playbook playbooks/07-k8s-cluster-setup.yml   # phases 1–4 + 3b (table below)
ansible-playbook playbooks/09-cilium-cni.yml          # CNI + Hubble; nodes flip to Ready
```

`07-k8s-cluster-setup.yml` phases:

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

The kubeadm kubeconfig lives in `/etc/kubernetes/admin.conf` on the CPs (playbook 07 also copies it to the admin user's `~/.kube/config`). The legacy K3s play overwrites `~/.kube/config` on the control machine — the two stacks cannot share one kubeconfig; use `KUBECONFIG` or separate contexts.

Hubble UI (the `hubble-ui` Service is ClusterIP): tunnel from your machine and open `http://localhost:12000`:

```bash
ssh -L 12000:<hubble-ui ClusterIP>:80 traipoap@192.168.1.11   # find the IP: kubectl get svc -n kube-system hubble-ui
# or on a CP: sudo env KUBECONFIG=/etc/kubernetes/admin.conf cilium hubble ui
```

### Companion playbooks

- `06-security-hardening.yml` — phased hardening (SSH drop-in, unattended upgrades, fail2ban, UFW **off by default**, optional sysctl); toggles in `inventory/group_vars/all.yml`, per-group firewall rules in `group_vars/controlplan.yml` / `workernode.yml` (they already allow the CNI VXLAN overlay `8472/udp` and keep `FORWARD` ACCEPT). Plan + rollback: `docs/security-hardening-plan.md`.
- `08-shutdown-vms.yml` — graceful guest-OS poweroff; refuses to run without `--limit` + `-e confirm_shutdown=true`.

## GitOps Workflow (legacy K3s stack)

Playbook `05-gitops-bootstrap` runs on the first master:

```bash
flux bootstrap github \
  --components-extra=image-reflector-controller,image-automation-controller,source-watcher \
  --owner=traipoap --repository=gitops --branch=main \
  --path=./clusters/staging --read-write-key --personal
```

- Flux provisions itself and creates the GitHub credentials to sync `traipoap/gitops`
- Watched path: `./clusters/staging` on `main` — commit Kustomizations, HelmReleases, ImagePolicies there and the cluster follows
- `--read-write-key` lets Flux push back (e.g. Flux-generated resources)
- Override `github_owner` / `github_repo` / `cluster_name` in `playbooks/05-gitops-bootstrap.yml`

## Storage

### NFS (super-node)

Driven by the `nfs` role variables (`roles/nfs/defaults/main.yml`):

- `nfs_disk_device` empty (default) → NFS exports a plain directory on the root filesystem
- Set it to a whole spare disk (+ `nfs_create_partition: true`) or a free partition (+ `false`) → the role partitions, formats ext4, and mounts it at `/nfs`
- Refuses to touch a device that is already mounted — never point it at the system root
- Export: `/nfs *(rw,sync,no_subtree_check,all_squash,anonuid=0,anongid=0)`

Intended for shared file state and as the backing volume for Garage.

### Garage (super-node, S3-compatible)

Single-node Garage 2.6.0 under a hardened systemd unit (`ProtectSystem=strict`, `NoNewPrivileges`, private tmp):

| Endpoint | Bind | Purpose |
|---|---|---|
| S3 API | node IPv4 `:3900` | region `garage`, root domain `*.s3.garage.localhost` |
| Web | node IPv4 `:3902` | root domain `*.web.garage.localhost` |
| Admin | node IPv4 `:3903` | token-protected — restrict via firewall |

- Data: `/nfs/data`, metadata: `/var/lib/garage`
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
| Hubble UI (in-cluster Service) | controlplan | 80 (ClusterIP — tunnel to reach) |
| HAProxy L7 LB / stats | super-node | 80 / 8080 |
| Syslog relay (in) / receivers (out) | super-node / all K8s nodes | 514 → 30514 |
| NFS | super-node | 2049 |
| Garage S3 / Web / Admin | super-node | 3900 / 3902 / 3903 (node IP) |

## Security

- Secrets never land in git: `secrets.auto.tfvars` is gitignored, Ansible reads env vars
- `06-security-hardening.yml` (plan: `docs/security-hardening-plan.md`): SSH hardening drop-in, unattended security upgrades, fail2ban (control node / lab / Tailscale peers in `ignoreip`), optional sysctl phase — **UFW is off by default**; enable via the toggles in `group_vars/all.yml` and pilot one node first. Per-group inbound rules (API 6443, etcd 2379–2380 on CPs, kubelet 10250, CNI VXLAN 8472/udp) live in `group_vars/controlplan.yml` / `workernode.yml`; `FORWARD` stays ACCEPT so the pod overlay works
- Garage systemd unit sandboxed; admin API on the node IP — restrict it with the firewall
- TLS 1.2+ enforced on HAProxy; Flux uses a narrowly-scoped PAT (`--personal --read-write-key`) on one repo

> Lab platform. For production: move `admin:securepass` out of the templates, restrict the NFS export to the cluster subnet, terminate TLS at the edge.

## Terraform State

State is stored remotely on **HCP Terraform** (organization `traipoap`, workspace `proxmox`), configured in `terraform/backend.tf`. The workspace runs in **local execution mode**: `terraform plan/apply` execute on your machine and push a new state version to HCP afterwards — every push is kept as a version you can browse and roll back to in the HCP UI (workspace → States tab).

```bash
cd terraform
terraform init          # links this directory to the HCP workspace
terraform state list    # lists resources in the remote state
terraform show          # dumps the full remote state
```

- Never run Terraform from a different directory or workspace — that is a different state.
- The HCP workspace holds the real state; local `*.tfstate` files are gitignored and no longer used.

## Destroying the Cluster

```bash
cd terraform
terraform destroy
```

Removes the cloned VMs and cloud-init snippets. Template VMs, the GitHub Flux repository, and local `~/.kube/config` are left in place.

## Troubleshooting

- **`wait_for_ssh` fails after ~5 minutes** — a VM never became SSH-reachable. Check the VM's serial console, `ssh_public_keys` in `secrets.auto.tfvars`, and the template VM's cloud-init support.
- **A VM got recreated when you changed `node_name`** — expected: `node_name` is ForceNew, so Terraform destroys and re-clones the VM on the new PVE node. Keep names/VM IDs stable; scale by adding/removing entries instead.
- **`flux bootstrap github` fails (playbook 05)** — `APP_GIT_SECRET` must be a PAT with read/write contents on the target repo; `ignore_errors: true` masks this — check the play log.
- **Worker won't join (legacy K3s, playbook 01)** — verify reachability to the first master on `:6443` and that the node token is readable on the master.
- **All nodes `NotReady` after playbook 07** — expected until a CNI is applied: run `09-cilium-cni.yml` (its `ipam.mode=kubernetes` allocates from the per-node CIDRs of `--pod-network-cidr=10.244.0.0/16`, so the ranges always match).
- **`x509: certificate signed by unknown authority` during a kubeadm join/token** — usually a stale `~/.kube/config` from an earlier `kubeadm init` (the CA changed after a reset/re-init). Always pass `--kubeconfig /etc/kubernetes/admin.conf` explicitly (the playbooks do).
- **Playbook 07 re-run refuses to continue** — the endpoint recorded in `kube-public/cluster-info` differs from the configured LB endpoint. Run `kubeadm reset -f` on the node (and any joined worker), then re-run.
- **`kubectl` not working locally** — the legacy K3s play overwrites `~/.kube/config`; the kubeadm flow keeps its kubeconfig in `/etc/kubernetes/admin.conf` on the CPs (copied to the admin user's `~/.kube/config` by playbook 07). The two stacks cannot share one kubeconfig — use `KUBECONFIG` or separate contexts.
- **Hubble UI unreachable** — the `hubble-ui` Service is ClusterIP; use the SSH tunnel from the Kubeadm section or `cilium hubble ui` on a control plane.
- **Garage credentials** — if auto-generated, the full values are in `/etc/garage.toml` and the systemd unit on the super-node.
- **HAProxy shows no backends** — confirm `inventory/hosts` and `haproxy.cfg.j2` were rendered by the latest `terraform apply` (both are generated files).
- **Ansible logs** — `ansible/logs/bootstrap-<timestamp>.log`
